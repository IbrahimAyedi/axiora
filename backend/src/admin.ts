import { createHash, randomUUID } from 'node:crypto';
import { reviewInsuranceChange } from './insurance-change.js';
import type { AuthClient, AuthPool } from './auth.js';
import { ConstatError, createConstatService } from './constats.js';

type Row = Record<string, unknown>;
export function createAdminService(pool: AuthPool) {
  async function transaction<T>(actor: string, write: boolean, operation: (client: AuthClient) => Promise<T>): Promise<T> {
    const client = await pool.connect(); let broken: Error | undefined;
    try {
      await client.query(write ? 'BEGIN' : 'BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
      // Re-check in the same transaction; decision inserts also enforce the active role via V004.
      const user = await client.query(`SELECT uid FROM axiora.users WHERE uid = $1
        AND role = 'admin' AND account_status = 'active'`, [actor]);
      if (!user.rows.length) throw new ConstatError(403, 'Admin access required');
      const value = await operation(client); await client.query('COMMIT'); return value;
    } catch (error) {
      try { await client.query('ROLLBACK'); } catch { broken = new Error('Admin rollback failed'); }
      if (error instanceof ConstatError && !broken) throw error;
      throw new ConstatError(503, 'Admin unavailable');
    } finally { client.release(broken); }
  }
  return {
    queue: (actor: string) => transaction(actor, false, async client => (await client.query<Row>(
      `SELECT * FROM axiora.admin_constat_queue ORDER BY submitted_at DESC, owner_uid, id LIMIT 50`)).rows),
    submitted: (actor: string) => transaction(actor, false, async client => (await client.query<Row>(
      `SELECT c.owner_uid, c.id, c.status, c.approval_status, c.reference_number, c.submitted_at,
        b.target_insurance_snapshot->>'coverageAtAccident' AS coverage_at_accident
       FROM axiora.constats c LEFT JOIN axiora.constat_parties b
         ON (b.owner_uid,b.constat_id,b.side)=(c.owner_uid,c.id,'B')
       WHERE c.status = 'submitted' ORDER BY c.submitted_at DESC,c.owner_uid,c.id LIMIT 50`)).rows),
    users: (actor: string) => transaction(actor, false, async client => (await client.query<Row>(
      `SELECT uid, email, first_name, last_name, full_name, phone, role, account_status, created_at
       FROM axiora.users ORDER BY uid LIMIT 50`)).rows),
    insurance: (actor: string) => transaction(actor, false, async client => (await client.query<Row>(
      `SELECT * FROM axiora.insurance_change_requests ORDER BY (status = 'pending') DESC, created_at DESC, id LIMIT 50`)).rows),
    reviewInsurance: (actor: string, id: string, decision: 'approved' | 'rejected', comment: string | undefined, key: string) =>
      transaction(actor, true, client => reviewInsuranceChange(client, actor, id, decision, comment, key)),
    notifications: (actor: string) => transaction(actor, false, async client => (await client.query<Row>(
      `SELECT id, recipient_uid, type, title, body, owner_uid, constat_id, insurance_request_id, read_at, created_at
       FROM axiora.notifications WHERE recipient_uid = $1 ORDER BY created_at DESC, id LIMIT 50`, [actor])).rows),
    markRead: (actor: string, id: string) => transaction(actor, true, async client => {
      const result = await client.query(`UPDATE axiora.notifications SET read_at = COALESCE(read_at, clock_timestamp())
        WHERE recipient_uid = $1 AND id = $2`, [actor, id]);
      if (!result.rowCount) throw new ConstatError(404, 'Notification not found');
    }),
    detail: (actor: string, owner: string, id: string) => transaction(actor, false, async client => {
      // Reuse the aggregate projection, including evidence, on this authorized read snapshot.
      const service = createConstatService({ connect: async () => ({
        query: async (sql, values) => /^(BEGIN|COMMIT|ROLLBACK)/.test(sql)
          ? { rows: [], rowCount: 0 } : client.query(sql, values), release() {}
      }) });
      const data = await service.get(owner, id);
      if (data.status !== 'submitted') throw new ConstatError(404, 'Constat not found');
      const decision = await client.query<Row>(`SELECT decision, comment, reviewed_by, reviewed_at
        FROM axiora.constat_admin_decisions WHERE owner_uid = $1 AND constat_id = $2`, [owner, id]);
      const partyB = data.approval_status === 'accepted' ? (await client.query<Row>(`
        SELECT driver_snapshot, vehicle_snapshot, insurance_snapshot, confirmed_at
        FROM axiora.constat_parties WHERE owner_uid = $1 AND constat_id = $2 AND side = 'B'
          AND confirmed_revision = $3`, [owner, id, data.current_revision])).rows[0] : undefined;
      return { ...data, owner_uid: owner, admin_review: decision.rows[0] ?? null,
        ...(partyB ? { party_b_profiles: partyB } : {}) };
    }),
    decide: (actor: string, owner: string, id: string, decision: string, comment: string | undefined, revision: number, key: string) =>
      transaction(actor, true, async client => {
        if (!['approved', 'rejected'].includes(decision) || !Number.isInteger(revision) || revision < 0
          || typeof key !== 'string' || key.length < 16 || key.length > 256
          || (comment !== undefined && (comment.length > 4000 || comment.includes('\0')))
          || (decision === 'rejected' && !comment?.trim())) throw new ConstatError(400, 'Invalid decision');
        const aggregate = await client.query<Row>(`SELECT status, approval_status, current_revision
          FROM axiora.constats WHERE owner_uid = $1 AND id = $2 FOR UPDATE`, [owner, id]);
        const row = aggregate.rows[0];
        if (!row) throw new ConstatError(404, 'Constat not found');
        const hash = createHash('sha256').update(JSON.stringify({ owner, id, decision, comment: comment ?? null, revision })).digest('hex');
        const receipt = await client.query<Row>(`SELECT request_sha256, response_body FROM axiora.api_idempotency
          WHERE actor_uid = $1 AND operation = 'admin-decision' AND request_key = $2`, [actor, key]);
        if (receipt.rows[0]) {
          if (receipt.rows[0].request_sha256 !== hash) throw new ConstatError(409, 'Idempotency key conflict');
          return { ...(receipt.rows[0].response_body as Row), idempotent: true, existingDecision: decision };
        }
        if (row.status !== 'submitted' || row.approval_status !== 'accepted') throw new ConstatError(409, 'Accepted constat required');
        if (row.current_revision !== revision) throw new ConstatError(412, 'Revision changed');
        const prior = await client.query('SELECT 1 FROM axiora.constat_admin_decisions WHERE owner_uid = $1 AND constat_id = $2', [owner, id]);
        if (prior.rows.length) throw new ConstatError(409, 'Decision already recorded');
        const receiptId = randomUUID(), response = { success: true, decision, idempotent: false };
        await client.query(`INSERT INTO axiora.api_idempotency
          (id, actor_uid, operation, request_key, request_sha256, owner_uid, constat_id, response_status, response_body)
          VALUES ($1,$2,'admin-decision',$3,$4,$5,$6,200,$7)`, [receiptId, actor, key, hash, owner, id, JSON.stringify(response)]);
        await client.query(`INSERT INTO axiora.constat_admin_decisions
          (owner_uid,constat_id,revision,decision,comment,reviewed_by,reviewed_at,idempotency_record_id)
          VALUES ($1,$2,$3,$4,$5,$6,clock_timestamp(),$7)`, [owner, id, revision, decision, comment ?? null, actor, receiptId]);
        // Immutable decision is the audit trail. Do not UPDATE an accepted parent (V004 forbids it).
        for (const recipient of (await client.query<{ user_uid: string }>(`SELECT user_uid FROM axiora.constat_parties
          WHERE owner_uid = $1 AND constat_id = $2 AND user_uid IS NOT NULL`, [owner, id])).rows) {
          await client.query(`INSERT INTO axiora.notifications
            (recipient_uid,id,type,title,body,owner_uid,constat_id) VALUES ($1,$2,$3,$4,$5,$6,$7)`,
          [recipient.user_uid, randomUUID(), decision === 'approved' ? 'admin_approval' : 'admin_rejection', 'Decision administrative',
            decision === 'approved' ? 'Constat approuve.' : 'Constat rejete.', owner, id]);
        }
        return response;
      })
  };
}
export type AdminService = ReturnType<typeof createAdminService>;
