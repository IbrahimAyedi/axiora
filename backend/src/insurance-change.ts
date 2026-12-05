import { createHash, randomUUID } from 'node:crypto';
import type { AuthClient, AuthPool } from './auth.js';
import { ConstatError } from './constats.js';
import { insuranceContract } from './insurance-contract.js';
import { lockProfilesSQL } from './profiles.js';

type Decision = 'approved' | 'rejected';
type RequestRow = { id: string; user_uid: string; old_normalized_number: string;
  requested_normalized_number: string; status: 'pending' | Decision; reviewed_by: string | null; admin_comment: string | null };
type Data = Record<string, unknown>;
const fields = 'id, user_uid, old_normalized_number, requested_normalized_number, status, reason, admin_comment, reviewed_by, reviewed_at, created_at';
const unavailable = () => new ConstatError(503, 'Insurance changes unavailable');
const stale = () => new ConstatError(412, 'Insurance request or current contract changed');
const duplicate = () => new ConstatError(409, 'Insurance contract is already reserved');

async function contract(client: AuthClient, value: string) {
  const result = insuranceContract(value, () => new ConstatError(400, 'Invalid insurance contract'));
  const { rows: [row] } = await client.query<{ key: string }>(
    'SELECT axiora.canonical_insurance_contract($1) AS key', [result.entered]);
  if (row?.key !== result.normalized) throw new ConstatError(409, 'Contract normalization mismatch');
  return result.normalized;
}

async function active(client: AuthClient, owner: string, lock = false) {
  const { rows } = await client.query<{ number: string; canonical: string }>(`SELECT normalized_number AS number,
    axiora.canonical_insurance_contract(normalized_number) AS canonical
    FROM axiora.insurance_user_links WHERE owner_uid = $1 AND status = 'active'${lock ? ' FOR UPDATE' : ''}`, [owner]);
  if (rows.length > 1) throw unavailable();
  return rows[0];
}

async function checkAvailable(client: AuthClient, number: string) {
  const { rows: [check] } = await client.query<{ ready: boolean }>(`SELECT EXISTS (SELECT 1 FROM pg_catalog.pg_index
    WHERE indexrelid = to_regclass('axiora.insurance_contract_canonical_uq')
      AND indrelid = to_regclass('axiora.insurance_user_links') AND indisunique AND indisvalid AND indisready) AS ready`);
  if (!check?.ready) throw unavailable();
  const { rows } = await client.query(`SELECT 1 FROM axiora.insurance_user_links
    WHERE axiora.canonical_insurance_contract(normalized_number) COLLATE "C" = $1`, [number]);
  if (rows.length) throw duplicate();
}

async function receipt(client: AuthClient, actor: string, operation: string, key: string, payload: unknown) {
  if (!/^[A-Za-z0-9_-]{16,128}$/.test(key)) throw new ConstatError(400, 'Invalid idempotency key');
  const hash = createHash('sha256').update(JSON.stringify(payload)).digest('hex');
  const { rows: [prior] } = await client.query<{request_sha256: string; response_body: Data}>(`SELECT request_sha256, response_body
    FROM axiora.api_idempotency WHERE actor_uid = $1 AND operation = $2 AND request_key = $3`, [actor, operation, key]);
  if (prior && prior.request_sha256 !== hash) throw new ConstatError(409, 'Idempotency key conflict');
  return { prior: prior?.response_body, save: (body: Data) => client.query(`INSERT INTO axiora.api_idempotency
    (id, actor_uid, operation, request_key, request_sha256, response_status, response_body)
    VALUES ($1,$2,$3,$4,$5,200,$6)`, [randomUUID(), actor, operation, key, hash, JSON.stringify(body)]) };
}

async function event(client: AuthClient, actor: string, id: string, status: 'pending' | Decision) {
  const eventId = randomUUID();
  await client.query(`INSERT INTO axiora.workflow_events
    (id, insurance_request_id, actor_uid, event_type, aggregate_version, from_state, to_state)
    VALUES ($1,$2,$3,$4,$5,$6,$7)`, [eventId, id, actor, 'insurance_change_' + status,
    status === 'pending' ? 1 : 2, status === 'pending' ? null : 'pending', status]);
  return eventId;
}

export function createInsuranceChangeService(pool: AuthPool) {
  async function transaction<T>(begin: string, operation: (client: AuthClient) => Promise<T>) {
    let client: AuthClient | undefined, broken: Error | undefined;
    try {
      client = await pool.connect();
      await client.query(begin);
      const value = await operation(client);
      await client.query('COMMIT');
      return value;
    } catch (error) {
      if (client) try { await client.query('ROLLBACK'); } catch { broken = new Error('Insurance rollback failed'); }
      if (!broken && error instanceof ConstatError) throw error;
      throw unavailable();
    } finally { client?.release(broken); }
  }
  return {
    state: (owner: string) => transaction('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY', async client => {
      const current = await active(client, owner);
      const { rows: [request] } = await client.query<RequestRow>(`SELECT ${fields} FROM axiora.insurance_change_requests
        WHERE user_uid = $1 ORDER BY (status = 'pending') DESC, created_at DESC, id DESC LIMIT 1`, [owner]);
      return { activeContract: current?.number ?? null, request: request ?? null };
    }),
    submit: (owner: string, expected: string, number: string, reason: string, key: string) => transaction('BEGIN', async client => {
      if (reason.length > 1000 || reason.includes('\0')) throw new ConstatError(400, 'Invalid reason');
      await client.query(lockProfilesSQL, [owner]);
      const recorded = await receipt(client, owner, 'insurance-submit', key, { expected, number, reason });
      if (recorded.prior) return { ...recorded.prior, idempotent: true };
      const current = await active(client, owner, true);
      if (!current || current.canonical !== await contract(client, expected)) throw stale();
      const requested = await contract(client, number);
      if (requested === current.canonical) throw new ConstatError(400, 'Insurance contract is unchanged');
      const pending = await client.query("SELECT 1 FROM axiora.insurance_change_requests WHERE user_uid = $1 AND status = 'pending'", [owner]);
      if (pending.rows.length) throw new ConstatError(409, 'Insurance request already pending');
      await checkAvailable(client, requested);
      const id = randomUUID();
      const result = await client.query<RequestRow>(`INSERT INTO axiora.insurance_change_requests
        (id, user_uid, old_normalized_number, requested_normalized_number, user_email_snapshot, user_full_name_snapshot, reason)
        SELECT $1, uid, $3, $4, email, full_name, $5 FROM axiora.users WHERE uid = $2 AND role = 'user' AND account_status = 'active'
        RETURNING ${fields}`, [id, owner, current.number, requested, reason.trim() || null]);
      if (result.rowCount !== 1) throw new ConstatError(403, 'Active user required');
      await event(client, owner, id, 'pending');
      const response = { activeContract: current.number, request: result.rows[0], idempotent: false };
      await recorded.save(response);
      return response;
    })
  };
}

async function replaceContract(client: AuthClient, request: RequestRow) {
  const { user_uid: owner, old_normalized_number: oldNumber, id } = request;
  const current = await active(client, owner, true);
  if (!current || current.number !== oldNumber) throw stale();
  const number = await contract(client, request.requested_normalized_number);
  await checkAvailable(client, number);
  const { rows: [fk] } = await client.query<{ ready: boolean }>(`SELECT EXISTS (SELECT 1 FROM pg_catalog.pg_constraint
    WHERE conrelid = to_regclass('axiora.insurance_user_links') AND conname = 'insurance_user_links_replaced_by_fkey'
      AND convalidated AND condeferrable AND condeferred) AS ready`);
  if (!fk?.ready) throw unavailable();
  const retired = await client.query(`UPDATE axiora.insurance_user_links
    SET status = 'changed', replaced_by = $3, changed_by_request_id = $4, changed_at = clock_timestamp()
    WHERE owner_uid = $1 AND normalized_number = $2 AND status = 'active'`, [owner, oldNumber, number, id]);
  if (retired.rowCount !== 1) throw stale();
  const inserted = await client.query(`INSERT INTO axiora.insurance_user_links
    (owner_uid, normalized_number, original_number, status) VALUES ($1,$2,$2,'active') ON CONFLICT DO NOTHING`, [owner, number]);
  if (inserted.rowCount !== 1) throw duplicate();

  // Preserve existing profiles and constat references. The replacement policy needs its own details and evidence.
  const profileId = 'profile_' + randomUUID();
  await client.query('INSERT INTO axiora.insurance_profiles (owner_uid, id, contract_number) VALUES ($1,$2,$3)', [owner, profileId, number]);
  await client.query(`INSERT INTO axiora.user_primary_profiles (owner_uid, insurance_profile_id) VALUES ($1,$2)
    ON CONFLICT (owner_uid) DO UPDATE SET insurance_profile_id = EXCLUDED.insurance_profile_id`, [owner, profileId]);
}

// Called inside the existing Admin transaction after server-side role validation.
export async function reviewInsuranceChange(client: AuthClient, actor: string, id: string,
  decision: Decision, comment: string | undefined, key: string) {
  const note = comment?.trim() || null;
  if (!['approved', 'rejected'].includes(decision) || (decision === 'rejected' && !note)
    || (note !== null && (note.length > 1000 || note.includes('\0')))) throw new ConstatError(400, 'Invalid insurance review');
  await client.query('SELECT pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended($1, 53224))', [JSON.stringify([actor, key])]);
  const recorded = await receipt(client, actor, 'insurance-review', key, { id, decision, note });
  if (recorded.prior) return { ...recorded.prior, idempotent: true };
  const { rows: [target] } = await client.query<{ user_uid: string }>('SELECT user_uid FROM axiora.insurance_change_requests WHERE id = $1', [id]);
  if (!target) throw new ConstatError(404, 'Insurance request not found');
  await client.query(lockProfilesSQL, [target.user_uid]);
  const { rows: [request] } = await client.query<RequestRow>(`SELECT ${fields} FROM axiora.insurance_change_requests
    WHERE id = $1 AND user_uid = $2 FOR UPDATE`, [id, target.user_uid]);
  if (!request) throw new ConstatError(404, 'Insurance request not found');
  if (request.status !== 'pending') {
    if (request.status === decision && request.reviewed_by === actor && request.admin_comment === note) {
      const response = { success: true, decision, idempotent: true };
      await recorded.save(response);
      return response;
    }
    throw stale();
  }
  if (decision === 'approved') await replaceContract(client, request);
  const reviewed = await client.query(`UPDATE axiora.insurance_change_requests
    SET status = $3, reviewed_by = $4, reviewed_at = clock_timestamp(), admin_comment = $5
    WHERE id = $1 AND user_uid = $2 AND status = 'pending'
      AND EXISTS (SELECT 1 FROM axiora.users WHERE uid = $4 AND role = 'admin' AND account_status = 'active')`,
  [id, request.user_uid, decision, actor, note]);
  if (reviewed.rowCount !== 1) throw stale();
  const eventId = await event(client, actor, id, decision);
  await client.query(`INSERT INTO axiora.notifications
    (recipient_uid,id,type,title,body,insurance_request_id,event_id) VALUES ($1,$2,$3,$4,$5,$6,$7)`,
  [request.user_uid, randomUUID(), 'insurance_change_' + decision, 'Modification de contrat',
    decision === 'approved' ? 'Votre demande a été approuvée.' : 'Votre demande a été rejetée.', id, eventId]);
  const response = { success: true, decision, idempotent: false };
  await recorded.save(response);
  return response;
}

export type InsuranceChangeService = ReturnType<typeof createInsuranceChangeService>;
