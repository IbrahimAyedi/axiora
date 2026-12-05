import { evidenceManifest } from './evidence-manifest.js';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import type { AuthClient, AuthPool } from './auth.js';
import { ConstatError, partyFields } from './constats.js';
import { insuranceContract } from './insurance-contract.js';
import { lockProfilesSQL } from './profiles.js';
import { coverageAtAccident, hasPartyBAuthority, lockPartyBMatchingSQL, matchesVerifiedVehicle, partyBIdentity,
  recordPartyBAuthority, verifiedPartyB, type PreparedPartyBAuthority } from './party-b-verification.js';

type Data = Record<string, unknown>;
type Points = Array<{ x: number; y: number; startsStroke?: boolean }>;
export type PartyBConfirmation = {
  revision: number;
  version: number;
  form: Data;
  nationalId?: string;
  driverPhone?: string;
  vin?: string;
  ownerName?: string;
  policyHolderName?: string;
  policyType?: string;
};

export interface WorkflowService {
  sign(owner: string, id: string, actor: string, side: 'A' | 'B', points: Points, revision: number): Promise<Data>;
  submit(owner: string, id: string, actor: string, requestKey: string,
    confirmation?: { expectedVersion: number; signature: Points }): Promise<Data>;
  issuePartyBInvitation(owner: string, id: string): Promise<Data>;
  revokePartyBInvitation(owner: string, id: string): Promise<void>;
  claimPartyBInvitation(actor: string, invitation: string): Promise<Data>;
  savePartyB(owner: string, id: string, actor: string, kind: 'driver' | 'vehicle' | 'insurance', snapshot: Data, revision: number, version: number): Promise<Data>;
  getForPartyB(owner: string, id: string, actor: string): Promise<Data>;
  respond(owner: string, id: string, actor: string, decision: 'accepted' | 'rejected' | 'correction', reason?: string, requestKey?: string,
    confirmation?: PartyBConfirmation): Promise<Data>;
  listNotifications(recipient: string, limit: number, offset: number): Promise<Data[]>;
  markNotificationRead(recipient: string, id: string): Promise<void>;
  reconcilePartyB?(actor: string): Promise<number>;
}

function json(value: unknown): string { return JSON.stringify(value); }
function hash(value: string): string { return createHash('sha256').update(value, 'utf8').digest('hex'); }
const invitationUnavailable = () => new ConstatError(404, 'Invitation unavailable', 'PARTY_B_INVITATION_UNAVAILABLE');
const requiredPartyBFields = ['driver_full_name', 'license_number', 'plate_number', 'brand', 'insurance_number', 'company_name'];
const needsPartyBImpact = (party: Data) =>
  ['party_a_invitation', 'independently_verified_contract'].includes(String(party.association_source));
const contractConflict = (code: string) => new ConstatError(409, 'Party B could not be securely associated', code);
const pendingRegistration = (c: Data) => c.status === 'submitted' && c.approval_status === 'none';
const latestInvitation = `SELECT e.metadata FROM axiora.workflow_events e
  WHERE e.owner_uid = c.owner_uid AND e.constat_id = c.id
    AND e.event_type IN ('party_b_invitation_issued','party_b_invitation_revoked')
  ORDER BY e.aggregate_version DESC LIMIT 1`;
function validPoints(value: unknown): value is Points {
  return Array.isArray(value) && value.length > 0 && value.length <= 5000
    && value.every(point => point && typeof point === 'object'
      && typeof point.x === 'number' && point.x >= 0 && point.x <= 1
      && typeof point.y === 'number' && point.y >= 0 && point.y <= 1
      && (point.startsStroke === undefined || typeof point.startsStroke === 'boolean'));
}

function isUnique(error: unknown): boolean {
  return typeof error === 'object' && error !== null && 'code' in error && error.code === '23505';
}

async function requireActiveReviewer(client: AuthClient, actor: string) {
  const result = await client.query(`SELECT 1 FROM axiora.users
    WHERE uid=$1 AND role='admin' AND account_status='active'`, [actor]);
  if (result.rows.length !== 1) throw new ConstatError(403, 'Admin access required');
}

export function createWorkflowService(pool: AuthPool,
  diagnose: (reason: string) => void = () => {}, prepared?: PreparedPartyBAuthority): WorkflowService & {
  reconcilePartyB(actor: string): Promise<number>;
  inspectPartyB(admin: string, actor: string): Promise<NonNullable<Awaited<ReturnType<typeof partyBIdentity>>>>;
  approvePartyB(admin: string, actor: string, decision: Parameters<typeof recordPartyBAuthority>[3]): Promise<{ matched: number }>;
} {
  async function transaction<T>(operation: (client: AuthClient) => Promise<T>): Promise<T> {
    const client = await pool.connect();
    let broken: Error | undefined;
    try {
      await client.query('BEGIN');
      const result = await operation(client);
      await client.query('COMMIT');
      return result;
    } catch (error) {
      try { await client.query('ROLLBACK'); } catch { broken = new Error('Workflow rollback failed'); }
      if (error instanceof ConstatError && !broken) throw error;
      throw new ConstatError(500, 'Workflow unavailable');
    } finally {
      client.release(broken);
    }
  }

  async function current(client: AuthClient, owner: string, id: string, lock = false, partyB?: string): Promise<Data> {
    const result = await client.query<Data>(
      `SELECT *
       FROM axiora.constats WHERE owner_uid = $1 AND id = $2 AND to_jsonb(constats)->>'discarded_at' IS NULL
       ${partyB === undefined ? '' : `AND status = 'submitted' AND EXISTS (
         SELECT 1 FROM axiora.constat_parties p
         WHERE p.owner_uid = $1 AND p.constat_id = $2 AND p.side = 'B' AND p.user_uid = $3)`}
       ${lock ? ' FOR UPDATE' : ''}`,
      partyB === undefined ? [owner, id] : [owner, id, partyB]);
    if (!result.rows[0]) throw new ConstatError(404, 'Constat not found');
    return result.rows[0];
  }

  async function currentForPartyBWrite(client: AuthClient, owner: string, id: string, actor: string) {
    if (actor !== owner) {
      try { return await current(client, owner, id, true, actor); }
      catch (error) {
        if (!(error instanceof ConstatError) || error.statusCode !== 404) throw error;
      }
    }
    throw new ConstatError(403, 'Party B action not permitted');
  }

  async function notify(client: AuthClient, recipient: string, owner: string, constatId: string,
    type: string, title: string, body: string, eventId: string, cycle = 1, actor = owner, fromState = type === 'constat_request' ? 'none' : 'pending', metadata: Data = {}, notifyOwner = false): Promise<void> {
    await client.query(
      `INSERT INTO axiora.workflow_events (id, owner_uid, constat_id, actor_uid, event_type, aggregate_version, from_state, to_state, metadata)
       SELECT $1, $2, $3, $4, $5, version, $6, approval_status, $7::jsonb FROM axiora.constats WHERE owner_uid = $2 AND id = $3`,
      [eventId, owner, constatId, actor, type, fromState,json(metadata)]);
    await client.query(
      `INSERT INTO axiora.notifications
       (recipient_uid, id, type, title, body, owner_uid, constat_id, event_id, cycle)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
       ON CONFLICT (recipient_uid, event_id) DO NOTHING`,
      [recipient, randomUUID(), type, title, body, owner, constatId, eventId, cycle]);
    if (notifyOwner) {
      await client.query(
        `INSERT INTO axiora.notifications
           (recipient_uid, id, type, title, body, owner_uid, constat_id, event_id, cycle)
         VALUES ($1,$2,'constat_party_b_joined',$3,$4,$1,$5,$6,$7)`,
        [owner, randomUUID(), 'La partie B a rejoint votre constat',
          'Le dossier est en attente de sa confirmation.', constatId, eventId, cycle]);
    }
  }

  async function notifyPartyB(client: AuthClient, owner: string, id: string, recipient: string, fromInvitation = false) {
    await notify(client, recipient, owner, id, 'constat_request', 'Nouveau constat à confirmer',
      'Un constat d’accident vous concernant est en attente de votre confirmation. Consultez le dossier et complétez vos informations.',
      randomUUID(), 1, fromInvitation ? recipient : owner, 'none', {}, fromInvitation);
  }

  async function declaredPartyB(client: AuthClient, owner: string, id: string) {
    const { rows: [declared] } = await client.query<Data>(`
      SELECT insurance_number,company_name,plate_number,
        axiora.canonical_insurance_contract(insurance_number) AS contract,
        (c.accident_at AT TIME ZONE 'Africa/Tunis')::date::text AS accident_date
      FROM axiora.official_form_parties f
      JOIN axiora.constats c ON (c.owner_uid,c.id)=(f.owner_uid,f.constat_id)
      WHERE (f.owner_uid,f.constat_id,f.side)=($1,$2,'B')`, [owner, id]);
    return declared;
  }

  async function associateVerifiedPartyB(client: AuthClient, owner: string, id: string, actor: string, constat: Data) {
    if (actor === owner || !pendingRegistration(constat)) return null;
    const proof = await verifiedPartyB(client, actor, owner, id);
    if (!proof || proof.contract !== constat.target_insurance_number) return null;
    const declared = await declaredPartyB(client, owner, id);
    if (!declared || declared.contract !== proof.contract || !matchesVerifiedVehicle(proof, declared)) return null;
    const associated = await client.query(`
      UPDATE axiora.constat_parties SET user_uid=$3, target_insurance_snapshot=$4::jsonb, updated_at=clock_timestamp()
      WHERE (owner_uid,constat_id,side)=($1,$2,'B') AND user_uid IS NULL AND target_insurance_snapshot IS NULL`,
    [owner, id, actor, json({
      version: 1, associatedUid: actor, source: 'independently_verified_contract',
      normalizedContractNumber: proof.contract, contractNumber: declared.insurance_number,
      verificationId: proof.verificationId, coverageAtAccident: coverageAtAccident(proof, declared.accident_date)
    })]);
    if (associated.rowCount !== 1) return null;
    const { rows: [updated] } = await client.query<Data>(`
      UPDATE axiora.constats SET approval_status='pending', approval_requested_at=clock_timestamp(),
        version=version+1, updated_at=clock_timestamp()
      WHERE owner_uid=$1 AND id=$2 AND status='submitted' AND approval_status='none'
      RETURNING id,status,approval_status,current_revision,submitted_at,approval_requested_at`, [owner, id]);
    if (!updated) throw new ConstatError(409, 'Constat changed; retry with a fresh read');
    await notify(client, actor, owner, id, 'constat_request', 'Nouveau constat à confirmer',
      'Un constat d’accident vous concernant est disponible. Consultez le dossier pour vérifier les informations et le confirmer.',
      randomUUID(), 1, actor, 'none', { source: 'independently_verified_contract' }, true);
    return updated;
  }

  async function reconcilePreparedPartyB(client: AuthClient, grant: PreparedPartyBAuthority) {
    if (Date.now() >= grant.expiresAt || grant.uid === grant.scope.owner) return 0;
    await client.query(lockPartyBMatchingSQL);
    const { owner, id } = grant.scope;
    const { rows: [candidate] } = await client.query<Data>(`
      SELECT c.* FROM axiora.constats c
      JOIN axiora.constat_parties b ON (b.owner_uid,b.constat_id,b.side)=(c.owner_uid,c.id,'B')
      JOIN axiora.users u ON u.uid=$3 AND u.email_normalized=$4 AND u.role='user' AND u.account_status='active'
      JOIN axiora.insurance_user_links l ON l.owner_uid=u.uid AND l.status='active' AND l.normalized_number=c.target_insurance_number
      WHERE (c.owner_uid,c.id)=($1,$2) AND c.current_revision=$5 AND c.status='submitted' AND c.approval_status='none'
        AND to_jsonb(c)->>'discarded_at' IS NULL AND b.user_uid IS NULL AND b.target_insurance_snapshot IS NULL
      FOR UPDATE OF c`, [owner, id, grant.uid, grant.email, grant.revision]);
    if (!candidate) return 0;
    const identity = await partyBIdentity(client, grant.uid, true);
    const declared = await declaredPartyB(client, owner, id);
    if (!identity || identity.contract !== candidate.target_insurance_number || !declared ||
        declared.contract !== identity.contract || !matchesVerifiedVehicle(identity, declared)) return 0;
    if (Date.now() >= grant.expiresAt) return 0;
    await requireActiveReviewer(client, grant.reviewer);
    await recordPartyBAuthority(client, grant.reviewer, grant.uid, { fingerprint: identity.fingerprint,
      source: grant.source, evidenceReference: grant.evidenceReference, scope: grant.scope });
    if (!await associateVerifiedPartyB(client, owner, id, grant.uid, candidate))
      throw new ConstatError(409, 'Constat changed; retry with a fresh read');
    return 1;
  }

  async function reconcile(client: AuthClient, actor: string, scope?: { owner: string; id: string }) {
    const identity = await partyBIdentity(client, actor);
    if (!identity) return 0;
    const { rows } = await client.query<{ owner_uid: string; id: string }>(`
      SELECT c.owner_uid,c.id FROM axiora.constats c
      JOIN axiora.constat_parties b ON (b.owner_uid,b.constat_id,b.side)=(c.owner_uid,c.id,'B')
      WHERE c.status='submitted' AND c.approval_status='none' AND b.user_uid IS NULL
        AND b.target_insurance_snapshot IS NULL AND c.target_insurance_number=$1 AND c.owner_uid<>$2
        AND to_jsonb(c)->>'discarded_at' IS NULL
        ${scope ? 'AND (c.owner_uid,c.id)=($3,$4)' : ''}
      ORDER BY c.owner_uid,c.id`, scope ? [identity.contract, actor, scope.owner, scope.id] : [identity.contract, actor]);
    let matched = 0;
    for (const { owner_uid: owner, id } of rows) {
      const constat = await current(client, owner, id, true);
      if (await associateVerifiedPartyB(client, owner, id, actor, constat)) matched++;
    }
    return matched;
  }

  async function party(client: AuthClient, owner: string, id: string, side: 'A' | 'B'): Promise<Data> {
    // All aggregate writes already hold the parent lock.
    const { rows } = await client.query<Data>(
      `SELECT cp.user_uid, ofp.signature, ofp.insurance_number, ofp.initial_impact_x,
          cp.target_insurance_snapshot->>'source' AS association_source, cp.completed_by,
          cp.driver_snapshot IS NOT NULL AND cp.vehicle_snapshot IS NOT NULL AND cp.insurance_snapshot IS NOT NULL AS has_profiles
       FROM axiora.constat_parties cp
       JOIN axiora.official_form_parties ofp USING (owner_uid, constat_id, side)
       WHERE cp.owner_uid = $1 AND cp.constat_id = $2 AND cp.side = $3`,
      [owner, id, side]);
    return rows[0] ?? {};
  }

  const sameSignature = (left: Points, right: Points) =>
    json(left.map(p => [p.x, p.y, p.startsStroke ?? false])) ===
    json(right.map(p => [p.x, p.y, p.startsStroke ?? false]));

  async function writeSignature(client: AuthClient, owner: string, id: string, side: 'A' | 'B', points: Points) {
    const updated = await client.query(
      `UPDATE axiora.official_form_parties SET signature = $4, updated_at = clock_timestamp()
       WHERE owner_uid = $1 AND constat_id = $2 AND side = $3 AND signature = '[]'::jsonb`,
      [owner, id, side, json(points)]);
    if (updated.rowCount !== 1) throw new ConstatError(409, 'Signature already recorded');
  }

  function requireDeferredPartyBInfo(partyB: Data, actor: string) {
    if (needsPartyBImpact(partyB) &&
      (partyB.completed_by !== actor || !partyB.has_profiles || typeof partyB.initial_impact_x !== 'number')) {
      throw new ConstatError(409, 'Party B information and impact are required', 'PARTY_B_DATA_INCOMPLETE');
    }
  }

  async function confirmPartyBForm(client: AuthClient, owner: string, id: string, actor: string,
    constat: Data, association: Data, confirmation: PartyBConfirmation) {
    if (constat.current_revision !== confirmation.revision || constat.version !== confirmation.version) {
      throw new ConstatError(412, 'Constat changed; read it again before retrying', 'REVISION_CONFLICT');
    }
    if (!Array.isArray(association.signature) || association.signature.length !== 0) {
      throw new ConstatError(409, 'Signed party B data is immutable');
    }
    const { signature, circumstance_ids: circumstances, ...fields } = confirmation.form;
    const invalid = () => new ConstatError(400, 'Invalid Party B confirmation');
    if (!validPoints(signature) || requiredPartyBFields.some(key =>
      typeof fields[key] !== 'string' || !(fields[key] as string).trim())) throw invalid();
    if (insuranceContract(fields.insurance_number).normalized !== insuranceContract(association.insurance_number).normalized) {
      throw new ConstatError(409, 'Party B insurance identity cannot be replaced');
    }
    for (const key of ['license_issue_date', 'insurance_valid_from', 'insurance_valid_to']) {
      const value = fields[key];
      if (value == null) continue;
      const date = new Date(String(value));
      if (!Number.isFinite(date.getTime()) || date.toISOString().slice(0, 10) !== value) throw invalid();
    }
    const { insurance_valid_from: from, insurance_valid_to: to, initial_impact_x: x, initial_impact_y: y } = fields;
    if ((from && to && String(from) > String(to)) || (x == null) !== (y == null)) throw invalid();
    if (x != null && !validPoints([{ x, y }])) throw invalid();
    const effectiveImpact = Object.hasOwn(fields, 'initial_impact_x') ? x : association.initial_impact_x;
    if (needsPartyBImpact(association) && typeof effectiveImpact !== 'number') {
      throw new ConstatError(409, 'Party B impact is required', 'PARTY_B_DATA_INCOMPLETE');
    }

    // The signed revision is immutable. Write only B's current declaration and snapshots.
    const entries = Object.entries(fields).filter(([key]) => Object.hasOwn(partyFields, key));
    await client.query(`UPDATE axiora.official_form_parties SET
      ${entries.map(([key], index) => `${key} = $${index + 3}`).join(', ')},
      owner_details = owner_details || $${entries.length + 3}::jsonb
      WHERE owner_uid = $1 AND constat_id = $2 AND side = 'B'`,
    [owner, id, ...entries.map(([, value]) => value), json({ name: confirmation.ownerName ?? '' })]);
    if (Array.isArray(circumstances)) {
      await client.query(`DELETE FROM axiora.constat_party_circumstances
        WHERE owner_uid=$1 AND constat_id=$2 AND side='B'`, [owner, id]);
      if (circumstances.length) await client.query(`INSERT INTO axiora.constat_party_circumstances
        (owner_uid,constat_id,side,circumstance_code)
        SELECT $1,$2,'B',code FROM unnest($3::text[]) AS code`, [owner, id, circumstances]);
    }
    const driver = { fullName: fields.driver_full_name, firstName: fields.driver_first_name,
      lastName: fields.driver_last_name, address: fields.driver_address, licenseNumber: fields.license_number,
      licenseIssueDate: fields.license_issue_date, nationalId: confirmation.nationalId, phoneNumber: confirmation.driverPhone };
    const vehicle = { plateNumber: fields.plate_number, brand: fields.brand, model: fields.vehicle_type_or_model,
      vin: confirmation.vin, ownerName: confirmation.ownerName };
    const insurance = { companyName: fields.company_name, insuranceNumber: fields.insurance_number,
      policyHolderName: confirmation.policyHolderName, policyType: confirmation.policyType, agency: fields.agency,
      startDate: from, endDate: to, insuredAddress: fields.insured_address };
    await client.query(`UPDATE axiora.constat_parties SET driver_snapshot=$3, vehicle_snapshot=$4,
      insurance_snapshot=$5, completed_at=clock_timestamp(), completed_by=$6
      WHERE owner_uid=$1 AND constat_id=$2 AND side='B' AND user_uid=$6`,
    [owner, id, json(driver), json(vehicle), json(insurance), actor]);
    await writeSignature(client, owner, id, 'B', signature);
    return signature;
  }

  function submissionResult(constat: Data, partyBUid?: unknown): Data {
    return { id: constat.id, status: constat.status, approval_status: constat.approval_status,
      revision: constat.current_revision, submitted_at: constat.submitted_at,
      approval_requested_at: constat.approval_requested_at, party_b_uid: partyBUid ?? null };
  }

  async function recordInvitation(client: AuthClient, owner: string, id: string, digest: string | null) {
    const constat = await current(client, owner, id, true);
    if (!pendingRegistration(constat)) throw invitationUnavailable();
    const updated = await client.query(
      `UPDATE axiora.constats c SET version = version + 1, updated_at = clock_timestamp()
       WHERE owner_uid = $1 AND id = $2 AND EXISTS (
         SELECT 1 FROM axiora.constat_parties b
         WHERE (b.owner_uid,b.constat_id,b.side) = (c.owner_uid,c.id,'B')
           AND b.user_uid IS NULL AND b.target_insurance_snapshot IS NULL)`, [owner, id]);
    if (updated.rowCount !== 1) throw invitationUnavailable();
    const { rows } = await client.query<Data>(
      `INSERT INTO axiora.workflow_events
         (id, owner_uid, constat_id, actor_uid, event_type, aggregate_version, from_state, to_state, metadata)
       SELECT $3, owner_uid, id, owner_uid, $4, version, 'none', 'none',
         CASE WHEN $5::text IS NULL THEN '{}'::jsonb ELSE
           jsonb_build_object('digest', $5::text, 'expires_at', clock_timestamp() + interval '24 hours') END
       FROM axiora.constats WHERE owner_uid = $1 AND id = $2
       RETURNING metadata->>'expires_at' AS expires_at`,
      [owner, id, randomUUID(), digest ? 'party_b_invitation_issued' : 'party_b_invitation_revoked', digest]);
    return rows[0]?.expires_at;
  }

  return {
    reconcilePartyB: actor => transaction(async client => {
      if (prepared?.uid === actor) return reconcilePreparedPartyB(client, prepared);
      if (!await hasPartyBAuthority(client, actor)) return 0;
      await client.query(lockPartyBMatchingSQL);
      return reconcile(client, actor);
    }),

    inspectPartyB: (admin: string, actor: string) => transaction(async client => {
      await requireActiveReviewer(client, admin);
      const identity = await partyBIdentity(client, actor);
      if (!identity) throw new ConstatError(409, 'Confirmed primary profiles are required');
      return identity;
    }),

    approvePartyB: (admin: string, actor: string, decision: Parameters<typeof recordPartyBAuthority>[3]) =>
      transaction(async client => {
        await requireActiveReviewer(client, admin);
        await client.query(lockPartyBMatchingSQL);
        await recordPartyBAuthority(client, admin, actor, decision);
        return { matched: await reconcile(client, actor, decision.scope) };
      }),

    sign: (owner, id, actor, side, points, revision) => transaction(async client => {
      if (!validPoints(points)) throw new ConstatError(400, 'Invalid signature');
      if (side === 'A' && actor !== owner) throw new ConstatError(403, 'Signature not permitted');
      const constat = side === 'A' ? await current(client, owner, id, true) :
        await currentForPartyBWrite(client, owner, id, actor);
      const existing = await party(client, owner, id, side);
      if (side === 'A') {
        // Party A must be the owner
        if (constat.status !== 'draft' || constat.submitted_at != null) {
          throw new ConstatError(403, 'Signature not permitted');
        }
      } else {
        if (actor === owner || existing.user_uid !== actor) throw new ConstatError(403, 'Signature not permitted');
        // Party B must be submitted and pending
        if (constat.status !== 'submitted' || constat.approval_status !== 'pending') {
          throw new ConstatError(409, 'Party B response is not available');
        }
        requireDeferredPartyBInfo(existing, actor);
      }
      if (constat.current_revision !== revision) throw new ConstatError(412, 'Constat changed; read it again before retrying', 'REVISION_CONFLICT');
      const existingSignature = existing.signature;
      if (Array.isArray(existingSignature) && existingSignature.length > 0) {
        if (validPoints(existingSignature) && sameSignature(existingSignature, points)) return { side, revision, recorded: true };
        throw new ConstatError(409, 'Signature already recorded');
      }
      await writeSignature(client, owner, id, side, points);
      if (side === 'A') {
        await client.query(
          `UPDATE axiora.constats SET version = version + 1, updated_at = clock_timestamp()
           WHERE owner_uid = $1 AND id = $2 AND status = 'draft' AND submitted_at IS NULL`,
          [owner, id]);
      }
      return { side, revision, recorded: true };
    }),

    submit: (owner, id, actor, requestKey, confirmation) => transaction(async client => {
      if (actor !== owner || requestKey.trim().length < 16 || requestKey.length > 256) {
        throw new ConstatError(400, 'Invalid submission request');
      }
      await client.query(lockPartyBMatchingSQL);
      const constat = await current(client, owner, id, true);
      if (constat.client_request_id === requestKey && constat.status === 'submitted') {
        return submissionResult(constat, (await party(client, owner, id, 'B')).user_uid);
      }
      if (constat.status !== 'draft' || constat.approval_status !== 'none' || constat.submitted_at != null) {
        throw new ConstatError(409, 'Constat is not an editable draft', 'SUBMISSION_STATE_CONFLICT');
      }
      if (confirmation && constat.version !== confirmation.expectedVersion) {
        throw new ConstatError(412, 'Constat changed; read it again before retrying', 'REVISION_CONFLICT');
      }
      const signed = await party(client, owner, id, 'A');
      if (confirmation) {
        if (!validPoints(confirmation.signature)) throw new ConstatError(400, 'Invalid signature');
        if (validPoints(signed.signature)) {
          if (!sameSignature(signed.signature, confirmation.signature)) throw new ConstatError(409, 'Signature already recorded');
        } else {
          await writeSignature(client, owner, id, 'A', confirmation.signature);
        }
      } else if (!validPoints(signed.signature)) {
        throw new ConstatError(409, 'Party A signature is required');
      }
      const unsignedB = await party(client, owner, id, 'B');
      if (unsignedB.user_uid != null) throw contractConflict('PARTY_B_ALREADY_ASSOCIATED');
      if (Array.isArray(unsignedB.signature) && unsignedB.signature.length > 0) {
        throw new ConstatError(409, 'Party B must sign through its authenticated session after submission');
      }
      const contract = insuranceContract(unsignedB.insurance_number, () => contractConflict('PARTY_B_CONTRACT_INVALID'));
      if (constat.target_insurance_number != null &&
        insuranceContract(constat.target_insurance_number, () => contractConflict('PARTY_B_CONTRACT_CONFLICT')).normalized !== contract.normalized) {
        throw contractConflict('PARTY_B_CONTRACT_CONFLICT');
      }
      // Registry membership validates the key. Access is established after the
      // signed revision has been stored, using the independent approval.
      const linked = await client.query<Data>(
        `SELECT l.owner_uid, l.status, u.role, u.account_status,
           axiora.canonical_insurance_contract(l.normalized_number) AS contract_key
         FROM axiora.insurance_user_links l JOIN axiora.users u ON u.uid=l.owner_uid
         WHERE (axiora.canonical_insurance_contract(l.normalized_number) COLLATE "C") =
               (axiora.canonical_insurance_contract($1) COLLATE "C") LIMIT 2 FOR SHARE OF l`, [contract.entered]);
      if (linked.rows.length > 1) throw contractConflict('PARTY_B_CONTRACT_AMBIGUOUS');
      const link = linked.rows[0];
      if (link?.owner_uid === owner) throw contractConflict('PARTY_B_CONTRACT_IS_OWNED_BY_A');
      if (link && (link.status !== 'active' || link.role !== 'user')) throw contractConflict('PARTY_B_CONTRACT_CONFLICT');
      if (link && link.account_status !== 'active') throw contractConflict('PARTY_B_ACCOUNT_INACTIVE');
      if (link && link.contract_key !== contract.normalized) throw contractConflict('PARTY_B_CONTRACT_INVALID');
      const contractSnapshot = {
        version:1, contractNumber:contract.entered, normalizedContractNumber:contract.normalized,
        associatedUid:null, source:'party_a_declaration'
      };
      const nextRevision = Number(constat.current_revision) + 1;
      // Each subquery is scoped to the locked aggregate. One round trip
      // replaces six independent reads and their E2E identity checks.
      const sections = [
        ['official_forms', ''], ['official_form_parties', ' ORDER BY side'],
        ['constat_parties', ' ORDER BY side'], ['constat_party_circumstances', ' ORDER BY side, circumstance_code'],
        ['constat_witnesses', ' ORDER BY position'], ['constat_scan_links', ' ORDER BY purpose, position']
      ].map(([table, order]) =>
        `ARRAY(SELECT row_to_json(t) FROM (SELECT * FROM axiora.${table}
          WHERE owner_uid = $1 AND constat_id = $2${order}) t) AS ${table}`);
      const aggregate = (await client.query<Data>(`SELECT ${sections.join(', ')}`, [owner, id])).rows[0];
      const snapshot = json({ constat, contractAssociation: contractSnapshot, ...aggregate });
      await client.query(
        `INSERT INTO axiora.constat_revisions
         (owner_uid, constat_id, revision, content, schema_version, content_sha256, created_by)
         VALUES ($1, $2, $3, $4, 1, $5, $1)`,
        [owner, id, nextRevision, snapshot, hash(snapshot)]);
      const confirmed = await client.query(
        `UPDATE axiora.constat_parties
         SET confirmed_at = clock_timestamp(), confirmed_by = $1, confirmed_revision = $3
         WHERE owner_uid = $1 AND constat_id = $2 AND side = 'A' AND user_uid = $1`,
        [owner, id, nextRevision]);
      if (confirmed.rowCount !== 1) throw new ConstatError(409, 'Party A confirmation unavailable');
      const updated = await client.query<Data>(
        `UPDATE axiora.constats
         SET status = 'submitted', approval_status = $6, submitted_at = clock_timestamp(),
             approval_requested_at = CASE WHEN $6 = 'pending' THEN clock_timestamp() END, client_request_id = $3,
             current_revision = $4, target_insurance_number = $5, version = version + 1, updated_at = clock_timestamp()
         WHERE owner_uid = $1 AND id = $2 AND status = 'draft' AND submitted_at IS NULL
         RETURNING id, status, approval_status, current_revision, submitted_at, approval_requested_at`,
        [owner, id, requestKey, nextRevision, contract.normalized, 'none']);
      if (updated.rowCount !== 1) throw new ConstatError(409, 'Constat changed; retry with a fresh read');
      if (typeof link?.owner_uid === 'string' && await hasPartyBAuthority(client, link.owner_uid)) {
        const associated = await associateVerifiedPartyB(client, owner, id, link.owner_uid,
          { ...updated.rows[0], target_insurance_number: contract.normalized });
        if (associated) return submissionResult(associated, link.owner_uid);
      }
      return submissionResult(updated.rows[0]);
    }),

    issuePartyBInvitation: (owner, id) => transaction(async client => {
      const invitation = randomBytes(32).toString('base64url');
      const expiresAt = await recordInvitation(client, owner, id, hash(invitation));
      if (!expiresAt) throw invitationUnavailable();
      return { invitation, expires_at: expiresAt };
    }),

    revokePartyBInvitation: (owner, id) => transaction(async client => {
      await recordInvitation(client, owner, id, null);
    }),

    claimPartyBInvitation: (actor, invitation) => transaction(async client => {
      if (!/^[A-Za-z0-9_-]{43}$/.test(invitation)) throw invitationUnavailable();
      const digest = hash(invitation);
      const { rows } = await client.query<{ owner_uid: string; id: string }>(
        `SELECT c.owner_uid, c.id FROM axiora.constats c
         JOIN axiora.constat_parties b ON (b.owner_uid,b.constat_id,b.side) = (c.owner_uid,c.id,'B')
         JOIN axiora.insurance_user_links l ON l.owner_uid = $1 AND l.status = 'active'
           AND l.normalized_number = c.target_insurance_number
         JOIN LATERAL (${latestInvitation}) invitation ON invitation.metadata->>'digest' = $2
         WHERE c.status = 'submitted' AND c.approval_status = 'none' AND c.owner_uid <> $1 AND b.user_uid IS NULL
           AND (invitation.metadata->>'expires_at')::timestamptz > clock_timestamp() LIMIT 2`, [actor, digest]);
      if (rows.length !== 1) {
        diagnose('invitation_or_registry_not_eligible');
        throw invitationUnavailable();
      }
      const { owner_uid: owner, id } = rows[0];
      const constat = await current(client, owner, id, true);
      if (!pendingRegistration(constat)) {
        diagnose('constat_state_changed');
        throw invitationUnavailable();
      }
      // Serialize profile changes with validation. Validate the current primary
      // profiles, not profile data or a user ID provided by the client.
      await client.query(lockProfilesSQL, [actor]);
      const eligible = await client.query(
        `SELECT 1 FROM axiora.users u
         JOIN axiora.insurance_user_links l ON l.owner_uid = u.uid
         JOIN axiora.user_primary_profiles p ON p.owner_uid = u.uid
         JOIN axiora.driver_profiles d ON (d.owner_uid,d.id) = (u.uid,p.driver_profile_id)
         JOIN axiora.vehicle_profiles v ON (v.owner_uid,v.id) = (u.uid,p.vehicle_profile_id)
         JOIN axiora.insurance_profiles i ON (i.owner_uid,i.id) = (u.uid,p.insurance_profile_id)
         WHERE u.uid = $1 AND u.role = 'user' AND u.account_status = 'active' AND l.status = 'active'
           AND l.normalized_number = $2 AND d.verification_status = 'confirmed'
           AND v.verification_status = 'confirmed' AND i.verification_status = 'confirmed'
           AND (axiora.canonical_insurance_contract(i.contract_number) COLLATE "C") = ($2 COLLATE "C")
         FOR SHARE OF l`, [actor, constat.target_insurance_number]);
      if (eligible.rows.length !== 1) {
        diagnose('account_or_primary_profiles_not_eligible');
        throw invitationUnavailable();
      }
      // This is the first and only write of the immutable association snapshot.
      const associated = await client.query(
        `UPDATE axiora.constat_parties SET user_uid = $3,
           target_insurance_snapshot = jsonb_build_object('version', 1, 'associatedUid', $3::text,
             'source', 'party_a_invitation', 'normalizedContractNumber', $4::text, 'contractNumber',
             (SELECT insurance_number FROM axiora.official_form_parties
              WHERE owner_uid = $1 AND constat_id = $2 AND side = 'B'))
         WHERE owner_uid = $1 AND constat_id = $2 AND side = 'B' AND user_uid IS NULL
           AND target_insurance_snapshot IS NULL AND EXISTS (
             SELECT 1 FROM axiora.constats c CROSS JOIN LATERAL (${latestInvitation}) invitation
             WHERE c.owner_uid = $1 AND c.id = $2 AND invitation.metadata->>'digest' = $5
               AND (invitation.metadata->>'expires_at')::timestamptz > clock_timestamp())`,
        [owner, id, actor, constat.target_insurance_number, digest]);
      if (associated.rowCount !== 1) {
        diagnose('invitation_or_association_changed_after_lock');
        throw invitationUnavailable();
      }
      await client.query(
        `UPDATE axiora.constats SET approval_status = 'pending', approval_requested_at = clock_timestamp(),
           version = version + 1, updated_at = clock_timestamp() WHERE owner_uid = $1 AND id = $2`, [owner, id]);
      await notifyPartyB(client, owner, id, actor, true);
      return { id, owner_uid: owner, status: 'submitted', approval_status: 'pending', revision: constat.current_revision };
    }),

    savePartyB: (owner, id, actor, kind, snapshot, revision, version) => transaction(async client => {
      const constat = await currentForPartyBWrite(client, owner, id, actor);
      const association = await party(client, owner, id, 'B');
      if (actor === owner || association.user_uid !== actor) throw new ConstatError(403, 'Party B data not permitted');
      if (constat.status !== 'submitted' || constat.approval_status !== 'pending') throw new ConstatError(409, 'Party B response is not available');
      if (constat.current_revision !== revision || constat.version !== version) throw new ConstatError(412, 'Constat changed; read it again before retrying');
      if (Array.isArray(association.signature) && association.signature.length) throw new ConstatError(409, 'Signed party B data is immutable');
      const allowed: Record<string, string[]> = {
        driver: ['fullName','licenseNumber','nationalId','phoneNumber','signature','initialImpact'],
        vehicle: ['brand','model','plateNumber','vin'],
        insurance: ['companyName','insuranceNumber','policyHolderName','policyType']
      };
      if (!Object.hasOwn(allowed, kind) || !snapshot || typeof snapshot !== 'object' || Array.isArray(snapshot)
        || Object.keys(snapshot).some(key => !allowed[kind].includes(key))
        || Object.entries(snapshot).some(([key, value]) => {
          if (key === 'signature') return !(Array.isArray(value) && (value.length === 0 || validPoints(value)));
          if (key === 'initialImpact') return !validPoints([value]);
          return !(key === 'nationalId' && value === null) &&
            (typeof value !== 'string' || value.length > 4000 || value.includes('\0'));
        })) {
        throw new ConstatError(400, 'Invalid party B data');
      }
      if (kind === 'insurance') {
        if (insuranceContract(snapshot.insuranceNumber).normalized !== insuranceContract(association.insurance_number).normalized) {
          throw new ConstatError(409, 'Party B insurance identity cannot be replaced');
        }
      }
      // kind is a closed whitelist, never a user-supplied SQL identifier.
      await client.query(`UPDATE axiora.constat_parties SET ${kind}_snapshot = $3,
        completed_at = CASE WHEN $4 THEN clock_timestamp() ELSE completed_at END,
        completed_by = CASE WHEN $4 THEN $5 ELSE completed_by END, updated_at = clock_timestamp()
        WHERE owner_uid = $1 AND constat_id = $2 AND side = 'B' AND user_uid = $5`,
        [owner, id, json(snapshot), kind === 'insurance', actor]);
      const mappings: Record<string, Record<string, string>> = {
        driver: {fullName:'driver_full_name',licenseNumber:'license_number',phoneNumber:'insured_phone_number'},
        vehicle: {brand:'brand',model:'vehicle_type_or_model',plateNumber:'plate_number'},
        insurance: {companyName:'company_name'}
      };
      const entries = Object.entries(mappings[kind]).filter(([key]) => Object.hasOwn(snapshot,key))
        .map(([key, column]) => [column, snapshot[key]]);
      if (kind === 'driver' && snapshot.initialImpact) {
        const impact = snapshot.initialImpact as Points[number];
        entries.push(['initial_impact_x', impact.x], ['initial_impact_y', impact.y]);
      }
      if (entries.length) await client.query(`UPDATE axiora.official_form_parties
        SET ${entries.map(([column], index) => `${column} = $${index + 3}`).join(', ')}, updated_at = clock_timestamp()
        WHERE owner_uid = $1 AND constat_id = $2 AND side = 'B'`, [owner, id, ...entries.map(([, value]) => value)]);
      await client.query(`UPDATE axiora.constats SET version = version + 1, updated_at = clock_timestamp()
        WHERE owner_uid = $1 AND id = $2`, [owner, id]);
      return { revision, version: version + 1 };
    }),

    getForPartyB: (owner, id, actor) => transaction(async client => {
      if (actor === owner) throw new ConstatError(404, 'Constat not found');
      const constat = await current(client, owner, id, true, actor);
      const association = await client.query<Data>(`SELECT user_uid, driver_snapshot, vehicle_snapshot, insurance_snapshot,
          completed_at, completed_by, confirmed_at, confirmed_by, confirmed_revision,
          target_insurance_snapshot->>'coverageAtAccident' AS coverage_at_accident,
          target_insurance_snapshot->>'source' AS association_source,
          (SELECT decision FROM axiora.constat_admin_decisions WHERE owner_uid=$1 AND constat_id=$2) AS admin_review_status
         FROM axiora.constat_parties WHERE owner_uid = $1 AND constat_id = $2 AND side = 'B'`, [owner,id]);
      if (actor === owner || association.rows[0]?.user_uid !== actor || constat.status !== 'submitted') {
        throw new ConstatError(404, 'Constat not found');
      }
      const form = await client.query<Data>(`SELECT * FROM axiora.official_forms WHERE owner_uid = $1 AND constat_id = $2`, [owner,id]);
      const parties = await client.query<Data>(`SELECT *, license_issue_date::text AS license_issue_date,
          insurance_valid_from::text AS insurance_valid_from, insurance_valid_to::text AS insurance_valid_to
         FROM axiora.official_form_parties WHERE owner_uid = $1 AND constat_id = $2 ORDER BY side`, [owner,id]);
      const circumstances = await client.query<Data>(`SELECT side, circumstance_code FROM axiora.constat_party_circumstances
         WHERE owner_uid = $1 AND constat_id = $2 ORDER BY circumstance_code`, [owner,id]);
      const witnesses = await client.query<Data>(`SELECT name, address, phone_number, passenger_of FROM axiora.constat_witnesses
         WHERE owner_uid = $1 AND constat_id = $2 ORDER BY position`, [owner,id]);
      return { ...constat, media: await evidenceManifest(client, owner, id), party_b_uid: actor,
        admin_review_status: association.rows[0].admin_review_status,
        coverage_at_accident: association.rows[0].coverage_at_accident,
        party_b_impact_required: needsPartyBImpact(association.rows[0]),
        party_b_profiles: association.rows[0], official_form_parties: parties.rows,
        official_form: { ...form.rows[0], witnesses: witnesses.rows,
          ...Object.fromEntries(parties.rows.map(({side,...value}) => [side === 'A' ? 'party_a' : 'party_b', {
            ...value, circumstance_ids: circumstances.rows.filter(row => row.side === side).map(row => row.circumstance_code)
          }])) } };
    }),

    respond: (owner, id, actor, decision, reason, requestKey, confirmation) => transaction(async client => {
      if (!requestKey || requestKey.trim().length < 16 || requestKey.length > 256) throw new ConstatError(400, 'Invalid response request');
      const constat = await currentForPartyBWrite(client, owner, id, actor);
      
      // Verify actor is party B via constat_parties
      const partyBData = await party(client, owner, id, 'B');
      
      if (partyBData.user_uid !== actor || actor === owner) {
        throw new ConstatError(403, 'Response not permitted');
      }
      
      // Authorize even on replay. Bind the immutable result to actor and exact payload.
      if (!['accepted', 'rejected', 'correction'].includes(decision) || (confirmation && decision !== 'accepted')
        || (reason !== undefined && (reason.length > 4000 || reason.includes('\0')))) {
        throw new ConstatError(400, 'Invalid response request');
      }
      const requestHash = hash(json({ decision, reason: reason ?? null, confirmation }));
      const existing = await client.query<{ decision: string; approval_response: string | null; responded_by: string; request_sha256: string }>(
        `SELECT decision, approval_response, responded_by, request_sha256 FROM axiora.constat_response_idempotency
         WHERE owner_uid = $1 AND constat_id = $2 AND idempotency_key = $3`, [owner, id, requestKey]);
      if (existing.rows[0]) {
        const cached = existing.rows[0];
        if (cached.responded_by !== actor || cached.request_sha256 !== requestHash) {
          throw new ConstatError(409, 'Idempotency key already used for another response');
        }
        return { id, approval_status: cached.decision, approval_response: cached.approval_response };
      }
      if (constat.status !== 'submitted' || constat.approval_status !== 'pending') {
        throw new ConstatError(409, 'Constat is not awaiting Party B');
      }
      if (decision === 'rejected' && (!reason || reason.trim().length === 0)) {
        throw new ConstatError(400, 'A rejection reason is required');
      }
      let signature = partyBData.signature;
      if (confirmation) {
        signature = await confirmPartyBForm(client, owner, id, actor, constat, partyBData, confirmation);
      } else if (decision === 'accepted') {
        if (!validPoints(partyBData.signature)) throw new ConstatError(409, 'Party B signature is required');
        requireDeferredPartyBInfo(partyBData, actor);
      }
      if (decision === 'correction') {
        await client.query(
          `INSERT INTO axiora.constat_corrections
           (owner_uid, constat_id, id, cycle, requested_by, reason, requested_at, base_revision)
           VALUES ($1, $2, $3, COALESCE((SELECT max(cycle) + 1 FROM axiora.constat_corrections
             WHERE owner_uid = $1 AND constat_id = $2), 1), $4, $5, clock_timestamp(), $6)`,
          [owner, id, randomUUID(), actor, reason?.trim() || 'Correction demandée', constat.current_revision]);
      }
      const approvalResponse = decision === 'correction' ? null : decision;
      await client.query(
        `UPDATE axiora.constat_parties
         SET confirmed_at = CASE WHEN $3 = 'accepted' THEN clock_timestamp() ELSE confirmed_at END,
             confirmed_by = CASE WHEN $3 = 'accepted' THEN $4 ELSE confirmed_by END,
             confirmed_revision = CASE WHEN $3 = 'accepted' THEN $5 ELSE confirmed_revision END,
             rejected_at = CASE WHEN $3 = 'rejected' THEN clock_timestamp() ELSE rejected_at END,
             rejected_by = CASE WHEN $3 = 'rejected' THEN $4 ELSE rejected_by END,
             rejection_reason = CASE WHEN $3 = 'rejected' THEN $6 ELSE rejection_reason END
         WHERE owner_uid = $1 AND constat_id = $2 AND side = 'B' AND user_uid = $4`,
        [owner, id, decision, actor, constat.current_revision, reason?.trim() ?? null]);

      await client.query(
        `UPDATE axiora.constats
         SET approval_status = $3, approval_response = $4, approval_responded_at = CASE WHEN $4::text IS NULL THEN NULL ELSE clock_timestamp() END,
             approval_requested_at = approval_requested_at, version = version + 1, updated_at = clock_timestamp()
         WHERE owner_uid = $1 AND id = $2 AND approval_status = 'pending'`,
        [owner, id, decision, approvalResponse]);
      
      // Store idempotency record
      await client.query(
        `INSERT INTO axiora.constat_response_idempotency
         (owner_uid, constat_id, idempotency_key, decision, approval_response, responded_at, responded_by, request_sha256)
         VALUES ($1, $2, $3, $4, $5, clock_timestamp(), $6, $7)`,
        [owner, id, requestKey, decision, approvalResponse, actor, requestHash]);
      
      const eventId = randomUUID();
      await notify(client, owner, owner, id, 'constat_response', 'Réponse de la partie B',
        decision === 'accepted' ? 'La partie B a accepté le constat.'
          : decision === 'rejected' ? 'La partie B a refusé le constat.'
          : 'La partie B demande une correction.', eventId, 1, actor, 'pending', {revision:constat.current_revision,decision,reason:reason??null,partyBSignature:signature});
      return { id, approval_status: decision, approval_response: approvalResponse };
    }),

    listNotifications: (recipient, limit, offset) => transaction(async client => {
      const result = await client.query<Data>(
        `SELECT id, type, title, body, owner_uid, constat_id, read_at, created_at
         FROM axiora.notifications WHERE recipient_uid = $1
         ORDER BY created_at DESC, id LIMIT $2 OFFSET $3`,
        [recipient, limit, offset]);
      return result.rows;
    }),

    markNotificationRead: (recipient, id) => transaction(async client => {
      const result = await client.query(
        `UPDATE axiora.notifications SET read_at = COALESCE(read_at, clock_timestamp())
         WHERE recipient_uid = $1 AND id = $2`,
        [recipient, id]);
      if (result.rowCount !== 1) throw new ConstatError(404, 'Notification not found');
    })
  };
}
