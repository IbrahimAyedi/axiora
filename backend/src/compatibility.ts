import type { AuthClient } from './auth.js';
import { circumstanceIds } from './constats.js';

// Read-only, additive contract checks. Not a migration runner or a replacement
// for physical cluster identity, migration hashes or a complete SQL ACL audit.
export async function inspectCompatibility(client: AuthClient) {
  const structure = await client.query<Record<string, boolean>>(`SELECT
    to_regclass('axiora.constat_response_idempotency') IS NOT NULL AS v008,
    to_regprocedure('axiora.canonical_insurance_contract(text)') IS NOT NULL AS v009_function,
    EXISTS (SELECT 1 FROM pg_index WHERE indexrelid = to_regclass('axiora.insurance_contract_canonical_uq')
      AND indisunique AND indisvalid) AS v009_index,
    EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = to_regclass('axiora.insurance_user_links')
      AND conname = 'insurance_user_links_replaced_by_fkey' AND condeferrable AND condeferred AND convalidated) AS v010,
    to_regclass('axiora.circumstances') IS NOT NULL AS circumstances_table,
    to_regclass('axiora.admin_constat_queue') IS NOT NULL AS admin_queue,
    to_regclass('axiora.api_idempotency') IS NOT NULL AS admin_idempotency,
    to_regclass('axiora.constat_admin_decisions') IS NOT NULL AS admin_decisions`);
  const checks = { ...structure.rows[0] };
  if (checks.circumstances_table) {
    const reference = await client.query<{ code: string }>('SELECT code FROM axiora.circumstances ORDER BY code');
    checks.v011_reference_codes = reference.rows.length === circumstanceIds.length
      && circumstanceIds.every(code => reference.rows.some(row => row.code === code));
  } else checks.v011_reference_codes = false;
  const missing = Object.entries(checks).filter(([, value]) => value !== true).map(([name]) => name);
  return { compatible: missing.length === 0, checks, missing,
    scope: 'structure-and-reference-codes-only; ACL, labels, invariants and live workflow require separate validation' };
}
