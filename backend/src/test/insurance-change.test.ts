import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buildAppWithAuth } from '../app.js';
import { createAdminService } from '../admin.js';
import { createInsuranceChangeService } from '../insurance-change.js';
import { lockProfilesSQL } from '../profiles.js';
import type { AuthPool, AuthService } from '../auth.js';
import type { EvidenceService } from '../evidence.js';

const key = 'test-request-key-0001';
const nextKey = 'test-request-key-0002';
const uid = 'account-A';
const admin = 'reviewer';
const old = 'PREVIOUS-01';
const replacement = 'NEXT-02';
type Row = Record<string, unknown>;

function fixture() {
  const data = {
    links: new Map<string, Row>([[old, { owner: uid, status: 'active' }]]),
    requests: new Map<string, Row>(), receipts: new Map<string, Row>(),
    profiles: new Map<string, string>([['prior-profile', old]]),
    primary: 'prior-profile', events: [] as unknown[][], notifications: [] as unknown[][]
  };
  let tail = Promise.resolve();
  let failRegistryInsert = false;
  const sql: string[] = [];
  const pool: AuthPool = {
    async connect() {
      let unlock: () => void = () => {};
      let snapshot = structuredClone(data);
      return {
        release() { unlock(); },
        async query<T>(statement: string, args: readonly unknown[] = []) {
          const s = statement.replace(/\s+/g, ' ').trim();
          sql.push(s);
          const out = (rows: unknown[], rowCount = rows.length) => ({ rows: rows as T[], rowCount });
          if (s.startsWith('BEGIN') || s === 'COMMIT') return out([]);
          if (s === 'ROLLBACK') { Object.assign(data, snapshot); return out([]); }
          if (s.startsWith('SELECT uid FROM axiora.users')) return out(args[0] === admin ? [{ uid: admin }] : []);
          if (s.includes('53224')) return out([]);
          if (s === lockProfilesSQL) {
            const previous = tail;
            tail = new Promise<void>(resolve => { unlock = resolve; });
            await previous;
            snapshot = structuredClone(data);
            return out([]);
          }
          if (s.startsWith('SELECT request_sha256')) {
            const result = data.receipts.get(args.join('/'));
            return out(result ? [result] : []);
          }
          if (s.startsWith('INSERT INTO axiora.api_idempotency')) {
            data.receipts.set(args.slice(1, 4).join('/'), { request_sha256: args[4], response_body: JSON.parse(String(args[5])) });
            return out([], 1);
          }
          if (s.startsWith('SELECT normalized_number AS number')) {
            return out([...data.links].filter(([, row]) => row.owner === args[0] && row.status === 'active')
              .map(([number]) => ({ number, canonical: number.toUpperCase() })));
          }
          if (s.startsWith('SELECT axiora.canonical_insurance_contract')) return out([{ key: String(args[0]).toUpperCase() }]);
          if (s.startsWith('SELECT EXISTS')) return out([{ ready: true }]);
          if (s.startsWith('SELECT 1 FROM axiora.insurance_change_requests')) {
            return out([...data.requests.values()].filter(row => row.user_uid === args[0] && row.status === 'pending'));
          }
          if (s.startsWith('SELECT 1 FROM axiora.insurance_user_links')) {
            return out([...data.links.keys()].filter(number => number.toUpperCase() === args[0]));
          }
          if (s.startsWith('INSERT INTO axiora.insurance_change_requests')) {
            const row = { id: args[0], user_uid: args[1], old_normalized_number: args[2],
              requested_normalized_number: args[3], status: 'pending', reviewed_by: null, admin_comment: null };
            data.requests.set(String(args[0]), row);
            return out([row]);
          }
          if (s.startsWith('SELECT user_uid FROM axiora.insurance_change_requests') || s.includes('insurance_change_requests WHERE id =')) {
            const row = data.requests.get(String(args[0]));
            return out(row ? [row] : []);
          }
          if (s.includes('insurance_change_requests WHERE user_uid =')) {
            return out([...data.requests.values()].filter(row => row.user_uid === args[0]).slice(-1));
          }
          if (s.startsWith('UPDATE axiora.insurance_user_links')) {
            const row = data.links.get(String(args[1]));
            if (!row || row.owner !== args[0] || row.status !== 'active') return out([]);
            Object.assign(row, { status: 'changed', replaced_by: args[2], changed_by_request_id: args[3] });
            return out([], 1);
          }
          if (s.startsWith('INSERT INTO axiora.insurance_user_links')) {
            if (failRegistryInsert) return out([]);
            data.links.set(String(args[1]), { owner: args[0], status: 'active' });
            return out([], 1);
          }
          if (s.startsWith('INSERT INTO axiora.insurance_profiles')) {
            data.profiles.set(String(args[1]), String(args[2]));
            return out([], 1);
          }
          if (s.startsWith('INSERT INTO axiora.user_primary_profiles')) {
            data.primary = String(args[1]);
            return out([], 1);
          }
          if (s.startsWith('UPDATE axiora.insurance_change_requests')) {
            const row = data.requests.get(String(args[0]));
            if (!row || row.user_uid !== args[1] || row.status !== 'pending' || args[3] !== admin) return out([]);
            Object.assign(row, { status: args[2], reviewed_by: args[3], admin_comment: args[4] });
            return out([], 1);
          }
          if (s.startsWith('INSERT INTO axiora.workflow_events')) { data.events.push([...args]); return out([], 1); }
          if (s.startsWith('INSERT INTO axiora.notifications')) { data.notifications.push([...args]); return out([], 1); }
          assert.fail('Unexpected SQL: ' + s);
        }
      };
    }
  };
  return { insurance: createInsuranceChangeService(pool), review: createAdminService(pool), data, sql,
    simulateCompetingRegistryInsert: () => { failRegistryInsert = true; } };
}

test('approval replaces the active registry and primary profile, preserving historical profile and replaying once', async () => {
  const f = fixture();
  await f.insurance.submit(uid, old, replacement.toLowerCase(), 'Demo request', key);
  const pending = await f.insurance.state(uid);
  assert.equal(pending.request?.status, 'pending');
  assert.equal((await f.insurance.state('other')).request, null);
  const id = pending.request!.id;
  await assert.rejects(f.review.reviewInsurance(uid, id, 'approved', undefined, key), { statusCode: 403 });
  assert.equal((await f.review.reviewInsurance(admin, id, 'approved', undefined, key)).idempotent, false);
  assert.equal((await f.review.reviewInsurance(admin, id, 'approved', undefined, key)).idempotent, true);
  assert.equal((await f.review.reviewInsurance(admin, id, 'approved', undefined, nextKey)).idempotent, true);
  await assert.rejects(f.review.reviewInsurance(admin, id, 'rejected', 'Too late', key), { statusCode: 409 });
  assert.equal((await f.insurance.state(uid)).request?.status, 'approved');
  assert.equal((await f.insurance.state(uid)).activeContract, replacement);
  assert.equal(f.data.links.get(old)?.replaced_by, replacement);
  assert.equal(f.data.profiles.get('prior-profile'), old);
  assert.equal(f.data.profiles.get(f.data.primary), replacement);
  assert.deepEqual(f.data.events.map(e => e[4]), [1, 2]);
  assert.deepEqual(f.data.notifications.map(e => [e[0], e[2]]), [[uid, 'insurance_change_approved']]);
});

test('pending submissions are serialized by owner and a rejected request preserves the registry', async () => {
  const f = fixture();
  const results = await Promise.allSettled([
    f.insurance.submit(uid, old, replacement, '', key),
    f.insurance.submit(uid, old, 'OTHER', '', nextKey)
  ]);
  assert.equal(results[0].status, 'fulfilled');
  assert.equal(results[1].status, 'rejected');
  const id = (await f.insurance.state(uid)).request!.id;
  assert.equal((await f.insurance.submit(uid, old, replacement, '', key)).idempotent, true);
  await assert.rejects(f.review.reviewInsurance(admin, id, 'rejected', ' ', key), { statusCode: 400 });
  await f.review.reviewInsurance(admin, id, 'rejected', 'Reason', key);
  await assert.rejects(f.review.reviewInsurance(admin, id, 'approved', undefined, nextKey), { statusCode: 412 });
  assert.equal((await f.insurance.state(uid)).request?.status, 'rejected');
  assert.equal(f.data.links.get(old)?.status, 'active');
  assert.equal(f.data.primary, 'prior-profile');
  assert.equal(f.data.notifications[0][2], 'insurance_change_rejected');
  assert.equal(f.sql.filter(sql => sql === lockProfilesSQL).length, 5);
});

test('canonical duplicates and competing insert preserve original state', async () => {
  const f = fixture();
  f.data.links.set('taken', { owner: 'other', status: 'changed' });
  await assert.rejects(f.insurance.submit(uid, old, ' TAKEN ', '', key), { statusCode: 409 });
  await f.insurance.submit(uid, old, replacement, '', key);
  const id = (await f.insurance.state(uid)).request!.id;
  f.simulateCompetingRegistryInsert();
  await assert.rejects(f.review.reviewInsurance(admin, id, 'approved', undefined, key), { statusCode: 409 });
  assert.equal((await f.insurance.state(uid)).request?.status, 'pending');
  assert.equal(f.data.links.get(old)?.status, 'active');
  assert.equal(f.data.notifications.length, 0);
  assert.equal(f.sql.at(-1), 'COMMIT');
});

test('HTTP uses the bearer UID for submission and denies a regular user review', async t => {
  const f = fixture(), token = 'a'.repeat(43);
  const auth: AuthService = {
    async me(value) {
      const isAdmin = value === 'b'.repeat(43);
      return { uid: isAdmin ? admin : uid, role: isAdmin ? 'admin' : 'user',
        email: 'same@example.invalid', email_normalized: 'same@example.invalid' };
    },
    async register() { throw new Error('Unexpected register'); },
    async login() { throw new Error('Unexpected login'); },
    async logout() { throw new Error('Unexpected logout'); }
  };
  const readiness = { async query() { return { rowCount: 1 }; } };
  const app = buildAppWithAuth({ app: readiness, auth: readiness }, auth, { write() {} },
    undefined, undefined, undefined, undefined, { targets: {} },
    { auth, service: f.review, evidence: {} as EvidenceService }, f.insurance);
  t.after(() => app.close());
  const headers = { authorization: 'Bearer ' + token };
  const body = { expectedContract: old, requestedContract: replacement, reason: '', idempotencyKey: key };
  assert.equal((await app.inject({ method: 'POST', url: '/insurance-change', headers, payload: { ...body, user_uid: admin } })).statusCode, 400);
  const submitted = await app.inject({ method: 'POST', url: '/insurance-change', headers, payload: body });
  assert.equal(submitted.statusCode, 200);
  assert.equal(submitted.json().request.user_uid, uid);
  const url = '/admin/insurance/' + submitted.json().request.id + '/decision';
  const payload = { decision: 'approved', idempotencyKey: key };
  assert.equal((await app.inject({ method: 'POST', url, headers, payload })).statusCode, 403);
  const approved = await app.inject({ method: 'POST', url, headers: { authorization: 'Bearer ' + 'b'.repeat(43) }, payload });
  assert.equal(approved.statusCode, 200);
  assert.deepEqual(approved.json(), { success: true, decision: 'approved', idempotent: false });
});
