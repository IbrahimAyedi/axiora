import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import test from 'node:test';
import { buildAppWithAuth } from '../app.js';
import { AuthError, type AuthClient, type AuthService } from '../auth.js';
import { captureProfilesSQL } from '../profile-capture.js';
import { createProfileService, profileKinds, type ProfileKind } from '../profiles.js';

const headers = { authorization: `Bearer ${'t'.repeat(43)}` };
const readiness = { query: async () => ({ rowCount: 1 }) };
function setup() {
  const records = new Map<string, Record<string, unknown>>();
  const selections = new Map<string, Record<string, unknown>>();
  const queries: Array<{ sql: string; values?: readonly unknown[] }> = [];
  let uid = 'A', denied = false, released = 0, logs = '';
  const client: AuthClient = { release() { released++; }, async query<T>(sql: string, values?: readonly unknown[]) {
    queries.push({ sql, values });
    let rows: unknown[];
    if (sql === captureProfilesSQL) rows = selections.has(String(values![0])) ? [selections.get(String(values![0]))] : [];
    else {
      const kind = profileKinds.find(k => sql.includes(`FROM axiora.${k}_profiles p`))!;
      const row = records.get(`${values![0]}/${kind}/${values![1]}`);
      rows = row ? [{ profile: row, is_primary: selections.get(String(values![0]))?.[`${kind}_profile_id`] === row.id }] : [];
    }
    return { rows: rows as T[], rowCount: rows.length };
  } };
  const service = createProfileService({ connect: async () => client });
  const auth: AuthService = { register: async () => {}, login: async () => { throw Error(); }, logout: async () => {},
    me: async () => { if (denied) throw new AuthError(401, 'Authentication required');
      return { uid, email: '', email_normalized: '', role: 'user' }; } };
  const app = buildAppWithAuth({ app: readiness, auth: readiness }, auth, { write(v) { logs += v; } }, undefined, service);
  const add = (owner: string, kind: ProfileKind, id = 'same-id') => {
    const row = { owner_uid: owner, id, full_name: `Synthetic ${owner}`, plate_number: 'TEST', contract_number: 'TEST-CONTRACT',
      insured_full_name: 'TEST-INSURED', contract_type: 'TEST-TYPE', date_of_birth: '2000-02-29', start_date: '2026-01-01',
      verification_status: 'extracted', created_at: '2026-01-01T23:00:00.123456Z', updated_at: '2026-01-02T00:00:00.123000Z', raw_ocr: 'PRIVATE_OCR' };
    records.set(`${owner}/${kind}/${id}`, row); return row;
  };
  return { app, service, add, queries, selections, records, as: (owner: string) => { uid = owner; },
    deny: () => { denied = true; }, released: () => released, logs: () => logs };
}
for (const kind of profileKinds) test(`GET own ${kind}, collision, nonprimary, exact ETag and safe mapping`, async t => {
  const f = setup(); t.after(() => f.app.close()); f.add('A', kind); f.add('B', kind);
  const before = structuredClone([...f.records]);
  const r = await f.app.inject({ url: `/profiles/${kind}/same-id`, headers });
  assert.equal(r.statusCode, 200); assert.equal(r.json().profile.userId, 'A');
  assert.equal(r.json().profile.isPrimary, false); assert.equal(r.json().profile.verificationStatus, 'extracted');
  assert.equal(r.headers['cache-control'], 'no-store');
  assert.equal(r.headers.etag, '"' + createHash('sha256').update(r.body).digest('hex') + '"');
  assert.ok(!r.body.includes('PRIVATE_OCR')); assert.ok(!r.body.includes('owner_uid'));
  assert.deepEqual([...f.records], before); assert.equal(f.released(), 1);
  assert.deepEqual(f.queries[0].values, ['A', 'same-id']); assert.match(f.queries[0].sql, /p.owner_uid = \$1 AND p.id = \$2/);
  assert.ok(!f.queries[0].sql.includes('SELECT *')); assert.ok(f.queries.every(q => q.sql.trim().startsWith('SELECT')));
  f.as('B'); const b = await f.app.inject({ url: `/profiles/${kind}/same-id`, headers });
  assert.equal(b.json().profile.userId, 'B'); assert.notEqual(b.headers.etag, r.headers.etag);
});
test('foreign and absent profiles have identical 404; identifiers are parameters and absent from logs', async t => {
  const f = setup(); t.after(() => f.app.close()); f.add('B', 'driver', 'PRIVATE_IDENTIFIER');
  const foreign = await f.app.inject({ url: '/profiles/driver/PRIVATE_IDENTIFIER', headers });
  const missing = await f.app.inject({ url: '/profiles/driver/missing', headers });
  assert.equal(foreign.statusCode, 404); assert.equal(missing.statusCode, 404); assert.equal(foreign.body, missing.body);
  const id = "profile ' OR 1=1 --";
  await f.service.get('A', 'driver', id).catch(e => assert.equal(e.statusCode, 404));
  assert.deepEqual(f.queries.at(-1)!.values, ['A', id]); assert.ok(!f.queries.at(-1)!.sql.includes(id));
  assert.ok(!f.logs().includes('PRIVATE_IDENTIFIER')); assert.ok(!f.logs().includes(headers.authorization));
});
for (const state of ['missing', 'expired', 'revoked']) test(`${state} session: both GET routes return 401 before SQL`, async t => {
  const f = setup(); t.after(() => f.app.close()); if (state !== 'missing') f.deny();
  for (const url of ['/profiles/driver/same-id', '/profiles/primary']) {
    const r = await f.app.inject({ url, headers: state === 'missing' ? {} : headers });
    assert.equal(r.statusCode, 401); assert.equal(r.headers['cache-control'], 'no-store');
  }
  assert.equal(f.queries.length, 0);
});
test('kind and owner query rejected; POST unavailable', async t => {
  const f = setup(); t.after(() => f.app.close());
  for (const url of ['/profiles/admin/id', '/profiles/driver/id?owner_uid=B', '/profiles/primary?owner_uid=B'])
    assert.equal((await f.app.inject({ url, headers })).statusCode, 400);
  for (const method of ['POST'] as const)
    assert.equal((await f.app.inject({ method, url: '/profiles/driver/id', headers, payload: {} })).statusCode, 404);
  assert.equal(f.queries.length, 0);
});
for (const kinds of [[], ['driver'], [...profileKinds]]) test(`primary selection ${kinds.join('/') || 'absent'} preserved exactly`, async t => {
  const f = setup(); t.after(() => f.app.close());
  const selection: Record<string, unknown> = { links_valid: true };
  for (const kind of profileKinds) {
    const row = f.add('A', kind);
    selection[`${kind}_profile_id`] = kinds.includes(kind) ? row.id : null;
    selection[kind] = kinds.includes(kind) ? row : null;
  }
  if (kinds.length) f.selections.set('A', selection);
  const before = structuredClone([...f.selections]);
  const r = await f.app.inject({ url: '/profiles/primary', headers }); assert.equal(r.statusCode, 200);
  for (const kind of profileKinds) {
    assert.equal(r.json().primary[kind].id, kinds.includes(kind) ? 'same-id' : null);
    if (kinds.includes(kind)) assert.equal(r.json().primary[kind].profile.isPrimary, true);
    else assert.equal(r.json().primary[kind].profile, null);
  }
  assert.equal(r.headers.etag, '"' + createHash('sha256').update(r.body).digest('hex') + '"');
  assert.deepEqual([...f.selections], before); assert.equal(f.queries.length, 1);
});
test('insurance aliases, civil dates, unverified status and selected individual profile', async t => {
  const f = setup(); t.after(() => f.app.close()); const row = f.add('A', 'insurance'); row.verification_status = 'unverified';
  f.selections.set('A', { insurance_profile_id: row.id, insurance: row, links_valid: true });
  const r = await f.app.inject({ url: '/profiles/insurance/same-id', headers }); const p = r.json().profile;
  assert.equal(p.isPrimary, true); assert.equal(p.verificationStatus, 'unverified');
  assert.equal(p.contractNumber, p.insuranceNumber); assert.equal(p.insuredFullName, p.policyHolderName);
  assert.equal(p.contractType, p.policyType); assert.equal(p.startDate, '2026-01-01T00:00:00.000');
});
test('inconsistent primary selection fails closed without choosing another profile', async t => {
  const f = setup(); t.after(() => f.app.close()); f.add('A', 'driver');
  f.selections.set('A', { driver_profile_id: 'foreign', driver: f.add('B', 'driver', 'foreign'), links_valid: true });
  assert.equal((await f.app.inject({ url: '/profiles/primary', headers })).statusCode, 409);
  assert.equal(f.queries.length, 1); assert.equal(f.released(), 1);
});

test('database failure releases client, returns generic 500 and never logs private error', async t => {
  let released = 0, logs = '';
  const service = createProfileService({ async connect() { return {
    release() { released++; }, query: async () => { throw new Error('PRIVATE_DATABASE_PAYLOAD'); }
  }; } });
  const auth: AuthService = { register: async () => {}, login: async () => { throw Error(); }, logout: async () => {},
    me: async () => ({ uid: 'A', role: 'user', email: '', email_normalized: '' }) };
  const app = buildAppWithAuth({ app: readiness, auth: readiness }, auth, { write(v) { logs += v; } }, undefined, service);
  t.after(() => app.close());
  for (const url of ['/profiles/primary','/profiles/driver/id']) {
    const r = await app.inject({ url, headers }); assert.equal(r.statusCode,500);
    assert.equal(r.body,'{"error":"Profiles unavailable"}');assert.equal(r.headers.etag,undefined);
    assert.equal(r.headers['cache-control'],'no-store');
  }
  assert.equal(released,2);assert.ok(!logs.includes('PRIVATE_DATABASE_PAYLOAD'));
});
