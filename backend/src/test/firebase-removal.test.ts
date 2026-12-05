import { inspectCompatibility } from '../compatibility.js';
import { circumstanceIds } from '../constats.js';
import assert from 'node:assert/strict';
import test from 'node:test';
import { createHash, createHmac } from 'node:crypto';
import { buildAppWithAuth } from '../app.js';
import { aiTargets, serviceToken } from '../ai-proxy.js';
import { createAuthService, type AuthClient, type AuthService } from '../auth.js';
import { createAdminService } from '../admin.js';
import { createEvidenceService } from '../evidence.js';
import { evidenceManifest } from '../evidence-manifest.js';

const token = 't'.repeat(43), headers = { authorization: `Bearer ${token}` };
const pools = { app: { query: async () => ({ rowCount: 1 }) }, auth: { query: async () => ({ rowCount: 1 }) } };
const identity = (role = 'user'): AuthService => ({ register: async () => {}, logout: async () => {},
  login: async () => { throw new Error('unused'); }, me: async value => {
    if (value !== token) throw new Error('denied');
    return { uid: 'actor', email: 'test@example.invalid', email_normalized: 'test@example.invalid', role };
  } });

test('service authorization binds method, path, body, UID and audience with a short expiration', () => {
  const key = 'k'.repeat(32), bytes = Buffer.from('image');
  const [payload, signature] = serviceToken(key, 'document-ai', 'actor', 'POST', '/api/documents/extract', bytes).split('.');
  const claims = JSON.parse(Buffer.from(payload, 'base64url').toString());
  assert.equal(signature, createHmac('sha256', key).update(payload).digest('base64url'));
  assert.equal(claims.sub, 'actor'); assert.equal(claims.aud, 'document-ai');
  assert.equal(claims.exp - claims.iat, 30); assert.equal(claims.method, 'POST');
  assert.equal(claims.path, '/api/documents/extract');
  assert.equal(claims.sha256, createHash('sha256').update(bytes).digest('hex'));
});
test('AI configuration refuses remote/credentialed/wrong-port destinations and short keys', () => {
  assert.deepEqual(aiTargets({}).targets, {});
  for (const origin of ['http://example.com:5050', 'http://user:password@127.0.0.1:5050', 'http://127.0.0.1:5051', 'http://127.0.0.1:5050/path']) {
    assert.throws(() => aiTargets({ DOCUMENT_AI_SERVICE_KEY: 'k'.repeat(32), DOCUMENT_AI_ORIGIN: origin }));
  }
  assert.throws(() => aiTargets({ DOCUMENT_AI_SERVICE_KEY: 'short' }));
  const shared = 'test'.repeat(8);
  assert.throws(() => aiTargets({ DOCUMENT_AI_SERVICE_KEY: shared, DAMAGE_AI_SERVICE_KEY: shared }));
});
test('AI proxy rejects anonymous/admin callers, preserves multipart, signs actor and rewrites protected image path', async t => {
  let calls = 0;
  const app = buildAppWithAuth(pools, identity(), undefined, undefined, undefined, undefined, undefined, {
    targets: { 'damage-ai': { origin: 'http://127.0.0.1:5051', key: 'k'.repeat(32) } },
    fetch: (async (url, options) => {
      calls++; assert.equal(url, 'http://127.0.0.1:5051/api/predict');
      assert.equal(options?.redirect, 'error');
      const sent = options!.headers as Record<string, string>;
      assert.notEqual(sent.authorization, headers.authorization);
      const claims = JSON.parse(Buffer.from(sent.authorization.slice(7).split('.')[0], 'base64url').toString());
      assert.equal(claims.sub, 'actor'); assert.equal(claims.aud, 'damage-ai');
      assert.equal(Buffer.from(options!.body as Uint8Array).toString(), 'multipart-data');
      return new Response(JSON.stringify({ annotated_image_url: '/api/results/request/image.jpg' }), { headers: { 'content-type': 'application/json' } });
    }) as typeof fetch
  });
  t.after(() => app.close());
  assert.equal((await app.inject({ method: 'POST', url: '/ai/damage/api/predict' })).statusCode, 401);
  const reply = await app.inject({ method: 'POST', url: '/ai/damage/api/predict',
    headers: { ...headers, 'content-type': 'multipart/form-data; boundary=test' }, payload: Buffer.from('multipart-data') });
  assert.equal(reply.statusCode, 200, reply.body);
  assert.equal(reply.json().annotated_image_url, '/ai/damage/api/results/request/image.jpg');
  assert.equal(calls, 1);
  const admin = buildAppWithAuth(pools, identity('admin')); t.after(() => admin.close());
  assert.equal((await admin.inject({ method: 'GET', url: '/ai/damage/api/classes', headers })).statusCode, 403);
});
test('AI missing credentials and upstream auth errors fail closed', async t => {
  for (const configured of [false, true]) {
    const app = buildAppWithAuth(pools, identity(), undefined, undefined, undefined, undefined, undefined, {
      targets: configured ? { 'damage-ai': { origin: 'http://127.0.0.1:5051', key: 'k'.repeat(32) } } : {},
      fetch: (async () => new Response('private diagnostic', { status: 401 })) as typeof fetch
    }); t.after(() => app.close());
    const reply = await app.inject({ method: 'GET', url: '/ai/damage/api/classes', headers });
    assert.equal(reply.statusCode, 503); assert(!reply.body.includes('private'));
  }
});
test('unassociated B cannot reach storage; authorization uses aggregate owner and verified actor', async () => {
  const seen: string[] = [];
  const client: AuthClient = { release() {}, async query<T>(sql: string, values?: readonly unknown[]) {
    seen.push(sql);
    if (sql.includes('JOIN axiora.constat_parties')) assert.deepEqual(values, ['owner', 'constat', 'third']);
    return { rows: [] as T[], rowCount: 0 };
  } };
  await assert.rejects(createEvidenceService({ connect: async () => client }).read('owner', 'constat', 'scan', 'third'), { statusCode: 404 });
  assert(!seen.some(sql => sql.includes('SELECT f.storage_key')));
});
test('media manifest is owner scoped, preserves integrity metadata and excludes storage credentials', async () => {
  const client: AuthClient = { release() {}, async query<T>(sql: string, values?: readonly unknown[]) {
    assert.deepEqual(values, ['owner', 'constat']); assert.match(sql, /f.state = 'ready'/);
    return { rows: [{ id: 'scan', scan_type: 'vehicle_photo', purpose: 'photo', storage_provider: 'local',
      storage_key: 'key', sha256: 'a'.repeat(64), byte_length: '8', content_type: 'image/png' }] as T[], rowCount: 1 };
  } };
  const [scan] = await evidenceManifest(client, 'owner', 'constat');
  assert.equal(scan.userId, 'owner'); assert.equal(scan.evidence.byteLength, 8); assert.equal(scan.evidence.constatId, 'constat');
});
test('dedicated admin auth accepts only active SQL admin; user auth still refuses admin', async () => {
  const fakeHasher = { hash: async () => 'dummy', verify: async (hash: string) => hash === 'stored' };
  const client: AuthClient = { release() {}, async query<T>(sql: string) {
    return { rows: (sql.startsWith('SELECT') ? [{ uid: 'admin', email: 'a@example.invalid', email_normalized: 'a@example.invalid',
      role: 'admin', account_status: 'active', auth_version: 1, password_hash: 'stored', session_auth_version: 1, user_auth_version: 1 }] : []) as T[], rowCount: 1 };
  } };
  const pool = { connect: async () => client };
  const service = createAuthService(pool, fakeHasher, 'admin');
  assert.equal((await service.login('a@example.invalid', 'password')).user.role, 'admin');
  assert.equal((await service.me(token)).role, 'admin');
  await assert.rejects(createAuthService(pool, fakeHasher).login('a@example.invalid', 'password'), { statusCode: 401 });
});
test('admin routes reject an ordinary SQL user even if frontend sends role=admin', async t => {
  const service = createAdminService({ connect: async () => { throw new Error('must not connect'); } });
  const app = buildAppWithAuth(pools, identity(), undefined, undefined, undefined, undefined, undefined, { targets: {} }, {
    auth: identity(), service, evidence: { upload: async () => { throw new Error('unused'); }, read: async () => { throw new Error('unused'); } }
  }); t.after(() => app.close());
  assert.equal((await app.inject({ method: 'GET', url: '/admin/users', headers: { ...headers, 'x-role': 'admin' } })).statusCode, 403);
  assert.equal((await app.inject({ method: 'GET', url: '/admin/users' })).statusCode, 401);
});

test('admin decision records immutable review, receipt and party notifications without changing final parent', async () => {
  const trace: string[] = []; let receipt: any; let decision: any; let notifications = 0;
  const client: AuthClient = { release() {}, async query<T>(sql: string, values: readonly unknown[] = []) {
    trace.push(sql); let rows: any[] = [];
    if (sql.includes('SELECT uid FROM axiora.users')) rows = [{uid:'admin'}];
    else if (sql.includes('SELECT status, approval_status')) rows = [{status:'submitted',approval_status:'accepted',current_revision:2}];
    else if (sql.includes('SELECT request_sha256')) rows = receipt ? [receipt] : [];
    else if (sql.includes('SELECT 1 FROM axiora.constat_admin_decisions')) rows = decision ? [decision] : [];
    else if (sql.includes('INSERT INTO axiora.api_idempotency')) receipt = { request_sha256: values[3], response_body: JSON.parse(values[6] as string) };
    else if (sql.includes('INSERT INTO axiora.constat_admin_decisions')) { decision = values; assert.equal(values[5], 'admin'); }
    else if (sql.includes('SELECT user_uid FROM axiora.constat_parties')) rows = [{user_uid:'owner'},{user_uid:'party-b'}];
    else if (sql.includes('INSERT INTO axiora.notifications')) notifications++;
    else assert(['BEGIN','COMMIT','ROLLBACK'].includes(sql), 'unexpected SQL');
    return { rows: rows as T[], rowCount: rows.length };
  } };
  const service = createAdminService({ connect: async () => client });
  await assert.rejects(service.decide('admin','owner','constat','approved',undefined,1,'idempotency-key-123'), {statusCode:412});
  assert.equal(receipt, undefined); assert.equal(decision, undefined);
  const result = await service.decide('admin','owner','constat','approved',undefined,2,'idempotency-key-123');
  assert.equal(result.idempotent,false); assert.equal(notifications,2);
  const replay = await service.decide('admin','owner','constat','approved',undefined,2,'idempotency-key-123');
  assert.equal(replay.idempotent,true); assert.equal(notifications,2);
  await assert.rejects(service.decide('admin','owner','constat','rejected','reason',2,'idempotency-key-123'), {statusCode:409});
  assert(!trace.some(sql=>sql.startsWith('UPDATE axiora.constats')));
});

test('read-only compatibility detects missing objects without treating the migration ledger as proof', async () => {
  for (const present of [false, true]) {
    const sqlSeen: string[] = [];
    const client: AuthClient = { release() {}, async query<T>(sql: string) {
      sqlSeen.push(sql); assert(sql.startsWith('SELECT'));
      const rows = sql.includes('pg_index') ? [{ v008: present, v009_function: present, v009_index: present,
        v010: present, circumstances_table: true, admin_queue: present, admin_idempotency: present, admin_decisions: present }]
        : circumstanceIds.map(code=>({code}));
      return { rows: rows as T[], rowCount: rows.length };
    } };
    const result = await inspectCompatibility(client);
    assert.equal(result.compatible,present); assert.equal(sqlSeen.length,2);
    if (!present) assert(result.missing.includes('v008'));
  }
});
