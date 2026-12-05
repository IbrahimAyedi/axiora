import { createHash, randomUUID } from 'node:crypto';
import type { AuthClient } from './auth.js';
import { ConstatError } from './constats.js';

export const lockPartyBMatchingSQL =
  'SELECT pg_catalog.pg_advisory_xact_lock(53225, 1)';
const operation = 'party-b-contract-authority-v1';
const digest = (value: unknown) => createHash('sha256').update(JSON.stringify(value)).digest('hex');
const normalized = (value: unknown) =>
  typeof value === 'string' ? value.normalize('NFKC').trim().replace(/\s+/gu, ' ').toUpperCase() : '';
export function registrationKey(value: unknown): string {
  const text = normalized(value);
  const ordinaryPlate = text.replace(/\p{Bidi_Control}/gu, '').trim()
    .replace(/[٠-٩]/gu, digit => String(digit.charCodeAt(0) - 0x0660))
    .replace(/[۰-۹]/gu, digit => String(digit.charCodeAt(0) - 0x06f0));
  const match = /^(\d{1,4})[\s-]*(?:TU|تونس)[\s-]*(\d{1,4})$/u.exec(ordinaryPlate);
  if (match) {
    const [, left, right] = match;
    if (/[1-9]/u.test(left) && /[1-9]/u.test(right)) {
      // Reverse only where a four-digit number disambiguates the series.
      if (left.length <= 3) return `tn:${left}:${right}`;
      if (right.length <= 3) return `tn:${right}:${left}`;
    }
  }
  const literal = text.replace(/[\s-]/gu, '');
  return literal ? `literal:${literal}` : '';
}

type Identity = {
  uid: string; contract: string; insurer: string; insured: string;
  plate: string; vin: string | null; driver: string | null;
  coverage_start: string | null; coverage_end: string | null; fingerprint: string;
};
type Decision = {
  fingerprint: string; evidenceReference: string;
  source: 'insurer_confirmation' | 'independent_admin_review';
  scope?: { owner: string; id: string };
};

export type PreparedPartyBAuthority = Pick<Decision, 'source' | 'evidenceReference'> & {
  uid: string; email: string; reviewer: string; expiresAt: number;
  scope: { owner: string; id: string }; revision: number;
};

export async function partyBIdentity(client: AuthClient, uid: string, lock = false): Promise<Identity | null> {
  // A shared lock keeps the approved identity stable through the association.
  const { rows } = await client.query<Identity & { insured_plate: string | null }>(`
    SELECT u.uid, l.normalized_number AS contract, i.company_name AS insurer,
      i.insured_full_name AS insured, v.plate_number AS plate, v.vin,
      COALESCE(NULLIF(d.full_name,''),concat_ws(' ',d.first_name,d.last_name)) AS driver,
      i.start_date::text AS coverage_start, i.end_date::text AS coverage_end,
      i.vehicle_registration AS insured_plate,
      jsonb_build_array(p.driver_profile_id, p.vehicle_profile_id, p.insurance_profile_id,
        d.full_name,d.first_name,d.last_name,d.national_id,d.license_number,d.date_of_birth,
        v.plate_number,v.vin,i.contract_number,i.company_name,i.company_code,
        i.insured_full_name,i.vehicle_registration,i.vehicle_serial_number,
        i.start_date,i.end_date)::text AS fingerprint
    FROM axiora.users u
    JOIN axiora.insurance_user_links l ON l.owner_uid=u.uid AND l.status='active'
    JOIN axiora.user_primary_profiles p ON p.owner_uid=u.uid
    JOIN axiora.driver_profiles d ON (d.owner_uid,d.id)=(p.owner_uid,p.driver_profile_id)
    JOIN axiora.vehicle_profiles v ON (v.owner_uid,v.id)=(p.owner_uid,p.vehicle_profile_id)
    JOIN axiora.insurance_profiles i ON (i.owner_uid,i.id)=(p.owner_uid,p.insurance_profile_id)
    WHERE u.uid=$1 AND u.role='user' AND u.account_status='active'
      AND d.verification_status='confirmed' AND v.verification_status='confirmed' AND i.verification_status='confirmed'
      AND (axiora.canonical_insurance_contract(i.contract_number) COLLATE "C")=l.normalized_number
      AND (v.insurance_profile_id IS NULL OR v.insurance_profile_id=i.id)
    LIMIT 2 ${lock ? 'FOR SHARE OF l,p,d,v,i' : ''}`, [uid]);
  const [row] = rows;
  if (rows.length !== 1) return null;
  if (!row || !normalized(row.insurer) || !normalized(row.insured)) return null;
  const plate = registrationKey(row.plate);
  const insuredPlate = registrationKey(row.insured_plate);
  if (!plate || (insuredPlate && insuredPlate !== plate)) return null;
  const { insured_plate: _insuredPlate, ...identity } = row;
  return { ...identity, fingerprint: digest([uid, row.contract, row.fingerprint]) };
}

export async function verifiedPartyB(client: AuthClient, uid: string, owner: string, id: string) {
  const identity = await partyBIdentity(client, uid, true);
  if (!identity) return null;
  const { rows: [proof] } = await client.query<{ id: string }>(`
    SELECT id FROM axiora.api_idempotency
    WHERE operation=$1 AND response_body->>'subject'=$2 AND response_body->>'fingerprint'=$3
      AND (response_body->'scope' IS NULL OR (response_body->'scope'->>'owner'=$4 AND response_body->'scope'->>'id'=$5))
    ORDER BY created_at DESC,id DESC LIMIT 1`, [operation, uid, identity.fingerprint, owner, id]);
  return proof ? { ...identity, verificationId: proof.id } : null;
}

export async function recordPartyBAuthority(client: AuthClient, admin: string, uid: string, decision: Decision) {
  const identity = await partyBIdentity(client, uid);
  if (!identity || identity.fingerprint !== decision.fingerprint)
    throw new ConstatError(412, 'Confirmed profiles are unavailable or have changed');
  const { source, scope, evidenceReference } = decision;
  if (!['insurer_confirmation', 'independent_admin_review'].includes(source) ||
      !/^[A-Za-z0-9_-]{16,128}$/.test(evidenceReference))
    throw new ConstatError(400, 'Independent verification reference required');
  const proof = { subject: uid, fingerprint: identity.fingerprint, source,
    evidenceReferenceHash: digest(evidenceReference), ...(scope ? { scope } : {}) };
  const key = digest(proof);
  await client.query(`
    INSERT INTO axiora.api_idempotency (id,actor_uid,operation,request_key,request_sha256,response_status,response_body)
    VALUES ($1,$2,$3,$4,$4,200,$5::jsonb)
    ON CONFLICT (actor_uid,operation,request_key) DO NOTHING`,
  [randomUUID(), admin, operation, key, JSON.stringify(proof)]);
}

export async function hasPartyBAuthority(client: AuthClient, uid: string) {
  return (await client.query(`
    SELECT 1 FROM axiora.api_idempotency
    WHERE operation=$1 AND response_body->>'subject'=$2 LIMIT 1`, [operation, uid])).rows.length > 0;
}

export function matchesVerifiedVehicle(identity: Identity,
  expected: { insurance_number?: unknown; company_name?: unknown; plate_number?: unknown }) {
  // Contract key is resolved separately through the canonical SQL registry.
  const declared = registrationKey(expected.plate_number);
  return !!declared && normalized(expected.company_name) === normalized(identity.insurer) &&
    declared === registrationKey(identity.plate);
}

export function coverageAtAccident(identity: Identity, occurredOn: unknown) {
  if (typeof occurredOn !== 'string' || !identity.coverage_start || !identity.coverage_end) return 'unknown';
  if (occurredOn > identity.coverage_end) return 'expired';
  if (occurredOn < identity.coverage_start) return 'not_started';
  return 'within_declared_dates';
}
