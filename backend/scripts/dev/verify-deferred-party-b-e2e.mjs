import assert from 'node:assert/strict';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { performance } from 'node:perf_hooks';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { Pool } from 'pg';
import { checkFiles, credentials, guard, root, target, verifyPhysical } from './flutter-e2e-safety.mjs';
import { buildAppWithAuth } from '../../dist/app.js';
import { createAuthService } from '../../dist/auth.js';
import { createConstatService } from '../../dist/constats.js';
import { createProfileService } from '../../dist/profiles.js';
import { createWorkflowService } from '../../dist/workflow.js';
import { createAdminService } from '../../dist/admin.js';
import { createEvidenceService } from '../../dist/evidence.js';
import { createInsuranceChangeService } from '../../dist/insurance-change.js';

const [mode, baselineFolder] = process.argv.slice(2);
assert.equal(mode, '--rollback-fixtures');
assert.match(baselineFolder ?? '', /^deferred-party-b-performance-\d{8}-\d{6}$/);
const baselineDir = resolve(root, 'logs', baselineFolder, 'backend-dist-4008');
const { createWorkflowService: previousWorkflow } =
  await import(pathToFileURL(resolve(baselineDir, 'workflow.js')).href);
const { createConstatService: previousConstats } =
  await import(pathToFileURL(resolve(baselineDir, 'constats.js')).href);
const expectedTarget = { mode: 'flutter-e2e', database: target.database, databasePort: 55440, httpPort: 3302 };
const probe = async () => {
  const response = await fetch('http://127.0.0.1:3302/dev/target', { signal: AbortSignal.timeout(5000) });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), expectedTarget);
};
await probe();
const manifest = await checkFiles();
const secrets = await credentials();
const pool = new Pool({ ...target, user: 'axiora_e2e_operator', password: secrets.operator, ssl: false,
  max: 3, connectionTimeoutMillis: 3000, statement_timeout: 6000 });
const appProbePool = new Pool({ ...target, user: 'axiora_app', password: secrets.app, ssl: false,
  max: 1, connectionTimeoutMillis: 3000, statement_timeout: 6000 });
const c = await pool.connect();
const guardedOperator = guard(pool, 'axiora_e2e_operator', manifest);
const apps = [];
let stage = 'identity';
let injectFailure = false;
let sqlCount = 0;
let sqlFailure;
let queue = Promise.resolve();
let guardFixtureQueries = false;
let identityVerified = false;
const run = randomUUID();
const contract = name => `V4009-${run}-${name}`.toUpperCase();
const points = [{ x: 0.1, y: 0.2 }, { x: 0.4, y: 0.6 }];
const key = () => randomUUID();

async function verifyPinnedRole(role) {
  await checkFiles();
  await guardedOperator.query('SELECT 1');
  const result = await c.query(`SELECT current_database() db, current_user role,
    host(inet_server_addr()) host, inet_server_port() port, current_setting('session_replication_role') replication`);
  assert.deepEqual(result.rows, [{ db: target.database, role, host: target.host, port: target.port, replication: 'origin' }]);
  assert.deepEqual((await c.query('SELECT marker FROM axiora_e2e.identity')).rows, [{ marker: manifest.marker }]);
}

// Each service transaction exercises the real SQL and deferred constraints.
// A single outer ROLLBACK discards all synthetic users, sessions and dossiers.
function pinned(role) {
  return {
    query: async () => ({ rows: [], rowCount: 0 }),
    async connect() {
      const previous = queue;
      let release;
      queue = new Promise(resolve => { release = resolve; });
      await previous;
      try {
        await c.query(`SET LOCAL ROLE ${role}`);
        if (guardFixtureQueries) await verifyPinnedRole(role);
      }
      catch (error) { release(); throw error; }
      return {
        release,
        async query(sql, params) {
          sqlCount++;
          try {
            if (guardFixtureQueries && sql !== 'ROLLBACK') await verifyPinnedRole(role);
            if (sql.startsWith('BEGIN')) return await c.query('SAVEPOINT v4009_service');
            if (sql === 'COMMIT') {
              await c.query('SET CONSTRAINTS ALL IMMEDIATE');
              await c.query('SET CONSTRAINTS ALL DEFERRED');
              return await c.query('RELEASE SAVEPOINT v4009_service');
            }
            if (sql === 'ROLLBACK') {
              await c.query('ROLLBACK TO SAVEPOINT v4009_service');
              return await c.query('RELEASE SAVEPOINT v4009_service');
            }
            if (injectFailure && sql.includes('INSERT INTO axiora.notifications')) {
              injectFailure = false;
              throw new Error('Synthetic notification failure');
            }
            return await c.query(sql, params);
          } catch (error) {
            sqlFailure = { code: error.code, constraint: error.constraint, position: error.position,
              source: error.where?.match(/PL\/pgSQL function [\w.()]+ line \d+ at RAISE/)?.[0],
              query: sql.match(/^(?:UPDATE|INSERT INTO|SELECT|SET)\s+(?:[\w.]+)?/)?.[0] };
            throw error;
          }
        },
      };
    },
  };
}
const appPool = pinned('axiora_app');
const authPool = pinned('axiora_auth');
const auth = createAuthService(authPool);
const profiles = createProfileService(appPool);
const constats = createConstatService(appPool);
const evidence = createEvidenceService(appPool, resolve(root, 'logs', baselineFolder, 'fixture-evidence'));
const adminAuth = createAuthService(authPool, undefined, 'admin');
const admin = createAdminService(appPool);
function assemble(workflow, constatService = constats) {
  const app = buildAppWithAuth({ app: appPool, auth: authPool }, auth, { write() {} },
    constatService, profiles, evidence, workflow, undefined, { auth: adminAuth, service: admin, evidence },
    createInsuranceChangeService(appPool));
  apps.push(app);
  return app;
}
const app = assemble(createWorkflowService(appPool));
const legacy = assemble(previousWorkflow(appPool), previousConstats(appPool));
async function call(method, url, actor, payload, status = 200, server = app, extraHeaders = {}) {
  const headers = { ...extraHeaders, ...(actor?.token ? { authorization: `Bearer ${actor.token}` } : {}) };
  const response = await server.inject({ method, url, headers, payload });
  assert.equal(response.statusCode, status,
    `${stage}: expected ${method} status ${status}; got ${response.statusCode}; ${JSON.stringify(sqlFailure ?? {})}`);
  return { data: response.body ? response.json() : null, headers: response.headers };
}
const password = randomBytes(24).toString('base64url');
const email = label => `${run}-${label}@example.test`;
async function login(label, admin = false) {
  const { data } = await call('POST', admin ? '/admin/auth/login' : '/auth/login', null,
    { email: email(label), password });
  return { uid: data.user.uid, token: data.token };
}
async function register(label, admin = false) {
  await call('POST', '/auth/register', null, { email: email(label), password }, 202);
  if (admin) {
    await c.query('SET LOCAL ROLE axiora_owner');
    await c.query("UPDATE axiora.users SET role='admin' WHERE email_normalized=$1", [email(label)]);
  }
  return login(label, admin);
}
async function configure(actor, number, confirmed = true) {
  const values = {
    driver: { fullName: 'Conducteur synthétique', licenseNumber: 'TEST-LICENCE' },
    vehicle: { plateNumber: 'TEST-PLATE', brand: 'Test' },
    insurance: { companyName: 'Assurance synthétique', contractNumber: number },
  };
  for (const [kind, payload] of Object.entries(values)) {
    const path = `/profiles/${kind}/v4009-${kind}`;
    const created = await call('PUT', path, actor, payload, 201, app, { 'if-none-match': '*' });
    if (confirmed) await call('POST', `${path}/confirm`, actor, {}, 200, app, { 'if-match': created.headers.etag });
  }
  const primary = await call('GET', '/profiles/primary', actor);
  await call('PATCH', '/profiles/primary', actor,
    { driver: 'v4009-driver', vehicle: 'v4009-vehicle', insurance: 'v4009-insurance' },
    200, app, { 'if-match': primary.headers.etag });
}
const sketch = Array.from({ length: 158 }, (_, position) =>
  ({ x: position / 200, y: 0.4, startsStroke: position === 0 }));
const draft = (actor, number, withSignature = true) => call('POST', '/constats', actor, {
  accident_location: 'Fixture V4009',
  official_form: { sketch, party_a: { signature: withSignature ? points : [] },
    party_b: { insurance_number: number } },
}, 201);
async function attachPhoto(actor, draftId) {
  const scanId = key();
  const base64 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9ZlZsAAAAASUVORK5CYII=';
  await call('POST', `/constats/${draftId}/evidence`, actor,
    { scanId, scanType: 'vehicle_photo', purpose: 'photo', position: 0, contentType: 'image/png', base64 }, 201);
  return scanId;
}
const submit = (a, resource, idempotencyKey, status = 200, server = app) =>
  call('POST', `/constats/${resource.id}/submit`, a,
    server === legacy ? { idempotencyKey } : { idempotencyKey, expectedVersion: resource.version, signature: points },
    status, server);
const notes = async user => (await call('GET', '/notifications', user)).data.notifications;
const claim = (actor, invitation, status = 200) =>
  call('POST', '/constat-invitations/claim', actor, { invitation }, status);
const issue = async (a, id) => {
  const issued = await call('POST', `/constats/${id}/party-b-invitation`, a);
  assert.equal(issued.headers['cache-control'], 'no-store');
  return issued.data.invitation;
};
const measure = async operation => {
  const start = performance.now(), queries = sqlCount;
  const response = await operation();
  return { ms: +(performance.now() - start).toFixed(2), sql: sqlCount - queries,
    ...(response?.data ? { responseBytes: Buffer.byteLength(JSON.stringify(response.data)) } : {}) };
};

try {
  await c.query('BEGIN');
  const identity = await verifyPhysical(c, target.database, '7705867092680298236');
  assert.deepEqual((await c.query('SELECT marker FROM axiora_e2e.identity')).rows, [{ marker: manifest.marker }]);
  assert.equal(identity.id, manifest.systemIdentifier);
  identityVerified = true;
  console.log('PASS identity 127.0.0.1:55440 axiora_flutter_e2e / 7705867092680298236 and Fastify 3302');
  stage = 'registration A, unrelated actor and admin';
  const a = await register('a');
  const other = await register('other');
  const operator = await register('reviewer', true);
  await configure(a, contract('a'));
  await configure(other, contract('other'));

  stage = 'deferred submit, guarded reads and approval';
  const { data: { constat: createdOriginal } } = await draft(a, contract('b'), false);
  const photo = await attachPhoto(a, createdOriginal.id);
  const originalPath = `/constats/${createdOriginal.id}`;
  const baselineRead = await call('GET', originalPath, a, undefined, 200, legacy);
  const updatedRead = await call('GET', originalPath, a);
  assert.equal(updatedRead.headers.etag, baselineRead.headers.etag, '4008 draft ETag must be preserved');
  assert.deepEqual(updatedRead.data, baselineRead.data);
  const original = updatedRead.data.constat;
  const submittedKey = key();
  await submit(a, { ...original, version: original.version + 1 }, submittedKey, 412);
  const registered = await submit(a, original, submittedKey);
  assert.deepEqual([registered.data.id, registered.data.approval_status, registered.data.party_b_uid],
    [original.id, 'none', null]);
  assert.deepEqual((await submit(a, original, submittedKey)).data, registered.data);
  await submit(a, original, key(), 409);
  const amine = await call('GET', '/constats', a);
  assert(amine.data.constats.some(row => row.id === original.id && row.approval_status === 'none'));
  const prefix = `/constats/${a.uid}/${original.id}`;
  await call('GET', `${prefix}/party-view`, other, undefined, 404);
  await call('GET', `/constats/${original.id}/evidence/${photo}?ownerUid=${a.uid}`, other, undefined, 404);
  await call('GET', `/constats/${original.id}`, other, undefined, 404);
  await call('PATCH', `/constats/${original.id}`, a, { notes: 'forbidden' }, 409);
  await call('PATCH', `${prefix}/party-data`, other, { kind: 'driver', snapshot: {}, revision: 1, version: 2 }, 403);
  const decisionPath = `/admin/constats/${a.uid}/${original.id}/decision`;
  const decision = { decision: 'approved', revision: 1, idempotencyKey: key() };
  await call('POST', decisionPath, operator, decision, 409);
  const beforeQueue = (await call('GET', '/admin/queue', operator)).data.data;
  assert(!beforeQueue.some(row => row.id === original.id || row.constat_id === original.id));
  const oldCode = await issue(a, original.id);
  await claim(a, oldCode, 404);
  await claim(other, oldCode, 404);
  await call('DELETE', `/constats/${original.id}/party-b-invitation`, a, undefined, 204);

  stage = 'real signup, profiles, expiration, rollback';
  const b = await register('b');
  await claim(b, oldCode, 404);
  await configure(b, contract('b'), false);
  const preConfirmCode = await issue(a, original.id);
  await claim(b, preConfirmCode, 404);
  const insurancePath = '/profiles/insurance/v4009-insurance';
  const profile = await call('GET', insurancePath, b);
  const repeatProfile = await call('PATCH', insurancePath, b, { contractNumber: contract('b') }, 200, app,
    { 'if-match': profile.headers.etag });
  await call('PATCH', insurancePath, b, { contractNumber: contract('b') }, 200, app,
    { 'if-match': repeatProfile.headers.etag });
  for (const kind of ['driver', 'vehicle', 'insurance']) {
    const path = `/profiles/${kind}/v4009-${kind}`;
    const latest = await call('GET', path, b);
    await call('POST', `${path}/confirm`, b, {}, 200, app, { 'if-match': latest.headers.etag });
  }
  await call('PUT', '/profiles/insurance/v4009-duplicate', other,
    { companyName: 'Assurance synthétique', contractNumber: contract('b') }, 409, app, { 'if-none-match': '*' });
  await c.query('SET LOCAL ROLE axiora_owner');
  await c.query(`WITH bumped AS (
    UPDATE axiora.constats SET version=version+1 WHERE owner_uid=$1 AND id=$2 RETURNING version
  ) INSERT INTO axiora.workflow_events
    (id,owner_uid,constat_id,actor_uid,event_type,aggregate_version,from_state,to_state,metadata)
    SELECT $3,$1,$2,$1,'party_b_invitation_issued',version,'none','none',
      jsonb_build_object('digest',$4::text,'expires_at',clock_timestamp()-interval '1 second') FROM bumped`,
  [a.uid, original.id, key(), createHash('sha256').update(preConfirmCode).digest('hex')]);
  await claim(b, preConfirmCode, 404);
  const code = await issue(a, original.id);
  injectFailure = true;
  await claim(b, code, 500);
  assert.equal((await notes(b)).length, 0);
  await call('GET', `${prefix}/party-view`, b, undefined, 404);
  const association = await measure(() => claim(b, code));
  await claim(b, code, 404);
  await claim(other, code, 404);
  assert.equal((await notes(a)).filter(item => item.type === 'constat_party_b_joined').length, 1);
  const notices = await notes(b);
  assert.equal(notices.length, 1);
  assert.equal(notices[0].constat_id, original.id);
  await call('PATCH', `/notifications/${notices[0].id}/read`, other, undefined, 404);
  await call('PATCH', `/notifications/${notices[0].id}/read`, b);
  const relogin = await login('b');
  const refreshed = await notes(relogin);
  assert.equal(refreshed.length, 1);
  assert(refreshed[0].read_at);

  stage = 'B impact, B signature, acceptance and final decision';
  const view = (await call('GET', `${prefix}/party-view`, b)).data;
  assert.equal(view.id, original.id);
  assert.deepEqual(view.official_form.sketch, sketch);
  assert.deepEqual(view.official_form.party_a.signature, points);
  assert.deepEqual(view.official_form.party_b.signature, []);
  assert.equal(view.media[0].id, photo);
  const openedPhoto = await app.inject({ method: 'GET',
    url: `/constats/${original.id}/evidence/${photo}?ownerUid=${a.uid}`,
    headers: { authorization: `Bearer ${b.token}` } });
  assert.equal(openedPhoto.statusCode, 200);
  assert.match(openedPhoto.headers['content-type'], /image\/png/);
  const signature = { side: 'B', revision: view.current_revision, points };
  const acceptance = { decision: 'accepted', idempotencyKey: key() };
  await call('POST', `${prefix}/signature`, b, signature, 409);
  await call('POST', `${prefix}/response`, other, acceptance, 403);
  await call('POST', `${prefix}/response`, b, acceptance, 409);
  let version = view.version;
  const revision = view.current_revision;
  for (const [kind, snapshot] of Object.entries({
    driver: { fullName: 'Fixture B', licenseNumber: 'TEST-B', initialImpact: { x: 0.8, y: 0.4 } },
    vehicle: { brand: 'Fixture', plateNumber: 'TEST-B' },
    insurance: { insuranceNumber: contract('b'), companyName: 'Assurance synthétique' },
  })) {
    await call('PATCH', `${prefix}/party-data`, b, { kind, snapshot, revision, version: version - 1 }, 412);
    version = (await call('PATCH', `${prefix}/party-data`, b, { kind, snapshot, revision, version })).data.version;
  }
  await call('POST', `${prefix}/signature`, b, { ...signature, revision: revision + 1 }, 412);
  await call('POST', `${prefix}/signature`, b, signature);
  await call('POST', `${prefix}/signature`, b, signature);
  await call('POST', `${prefix}/response`, b, acceptance);
  await call('POST', `${prefix}/response`, b, acceptance);
  const queue = (await call('GET', '/admin/queue', operator)).data.data;
  assert(queue.some(row => row.id === original.id || row.constat_id === original.id));
  await call('POST', decisionPath, operator, { ...decision, revision: revision + 1 }, 412);
  await call('POST', decisionPath, operator, decision);
  await call('POST', decisionPath, operator, decision);
  const finalA = (await call('GET', `/constats/${original.id}`, a)).data.constat;
  const finalB = (await call('GET', `${prefix}/party-view`, b)).data;
  assert.deepEqual([finalA.id, finalB.id, finalA.current_revision, finalB.current_revision],
    [original.id, original.id, revision, revision]);
  assert.deepEqual([finalA.admin_review_status, finalB.admin_review_status, finalB.official_form.party_b.initial_impact_x],
    ['approved', 'approved', 0.8]);
  for (const actor of [a, b]) {
    assert.equal((await notes(actor)).filter(row => row.constat_id === original.id && row.type === 'admin_approval').length, 1);
  }
  console.log('PASS deferred flow, preserved ID, immutable revision, B impact, notification read/relogin, admin and rollback of injected failure');

  stage = 'two simultaneous HTTP claims';
  const { data: { constat: raceDraft } } = await draft(a, contract('b'));
  await submit(a, raceDraft, key());
  const raceCode = await issue(a, raceDraft.id);
  const makeClaim = () => app.inject({ method: 'POST', url: '/constat-invitations/claim',
    payload: { invitation: raceCode }, headers: { authorization: `Bearer ${b.token}` } });
  const concurrentReceipts = await Promise.all([makeClaim(), makeClaim()]);
  assert.deepEqual(concurrentReceipts.map(r => r.statusCode).sort(), [200, 404]);
  for (const actor of [a, b]) {
    assert.equal((await notes(actor)).filter(item => item.constat_id === raceDraft.id).length, 1);
  }
  console.log('PASS simultaneous HTTP claims with serialized PostgreSQL fixture connection');

  stage = 'guarded deferred associations';
  const guardedAssociations = [];
  for (let i = 0; i < 6; i++) {
    const { data: { constat } } = await draft(a, contract('b'));
    await submit(a, constat, key());
    const invitation = await issue(a, constat.id);
    guardFixtureQueries = true;
    try { guardedAssociations.push(await measure(() => claim(b, invitation))); }
    finally { guardFixtureQueries = false; }
  }

  stage = 'self, invalid and disabled contract';
  for (const [number, errorCode] of [[contract('a'), 'PARTY_B_CONTRACT_IS_OWNED_BY_A'],
    ['x'.repeat(101), 'PARTY_B_CONTRACT_INVALID']]) {
    const { data: { constat } } = await draft(a, number);
    assert.equal((await submit(a, constat, key(), 409)).data.code, errorCode);
  }
  await c.query('SET LOCAL ROLE axiora_owner');
  await c.query("UPDATE axiora.users SET account_status='disabled' WHERE uid=$1", [other.uid]);
  const { data: { constat: disabled } } = await draft(a, contract('other'));
  assert.equal((await submit(a, disabled, key(), 409)).data.code, 'PARTY_B_ACCOUNT_INACTIVE');
  console.log('PASS validation invalid, self, disabled, wrong account, unconfirmed profiles, no pre-association access');

  stage = 'reviewed historical workflow and paired benchmark';
  const reviewedNumber = contract('new-reviewed');
  const change = await call('POST', '/insurance-change', b, {
    expectedContract: contract('b'), requestedContract: reviewedNumber, reason: 'Fixture V4009', idempotencyKey: key(),
  });
  await call('POST', `/admin/insurance/${change.data.request.id}/decision`, operator,
    { decision: 'approved', idempotencyKey: key() });
  const measurements = { submitBefore: [], submitAfter: [], readBefore: [], readAfter: [], notifications: [],
    patchBefore: [], patchAfter: [], association: [association], guardedAssociation: guardedAssociations,
    guardedSubmitBefore: [], guardedSubmitAfter: [], guardedReadBefore: [], guardedReadAfter: [],
    guardedPatchBefore: [], guardedPatchAfter: [], guardedNotifications: [],
    guardedSelect: [], unguardedSelect: [], httpTarget: [] };
  for (let i = 0; i < 10; i++) {
    for (const [bucket, server] of i % 2 === 0
      ? [[measurements.submitBefore, legacy], [measurements.submitAfter, app]]
      : [[measurements.submitAfter, app], [measurements.submitBefore, legacy]]) {
      const { data: { constat: newDraft } } = await draft(a, reviewedNumber);
      await attachPhoto(a, newDraft.id);
      await call('POST', `/constats/${newDraft.id}/signature`, a, { side: 'A', revision: 0, points });
      const { data: { constat } } = await call('GET', `/constats/${newDraft.id}`, a);
      const idempotencyKey = key();
      bucket.push(await measure(async () => {
        const result = await submit(a, constat, idempotencyKey, 200, server);
        assert.equal(result.data.approval_status, 'pending');
        return result;
      }));
      if (i === 0) {
        const path = `/constats/${a.uid}/${constat.id}`;
        await call('POST', `${path}/signature`, b, signature);
        await call('POST', `${path}/response`, b, { decision: 'accepted', idempotencyKey: key() });
        await call('POST', `/admin${path}/decision`, operator, { ...decision, idempotencyKey: key() });
      }
    }
    for (const [reads, patches, server] of i % 2 === 0
      ? [[measurements.readBefore, measurements.patchBefore, legacy], [measurements.readAfter, measurements.patchAfter, app]]
      : [[measurements.readAfter, measurements.patchAfter, app], [measurements.readBefore, measurements.patchBefore, legacy]]) {
      const { data: { constat }, headers } = await draft(a, null, false);
      reads.push(await measure(() => call('GET', `/constats/${constat.id}`, a, undefined, 200, server)));
      patches.push(await measure(() => call('PATCH', `/constats/${constat.id}`, a,
        { notes: 'Fixture benchmark V4009' }, 200, server, { 'if-match': headers.etag })));
    }
    measurements.notifications.push(await measure(() => call('GET', '/notifications', b)));
  }
  console.log('PASS historical reviewed link, B signature and admin decision');
  stage = 'paired benchmark with flutter-e2e request guards';
  for (let i = 0; i < 6; i++) {
    const modes = i % 2 === 0 ? [['Before', legacy], ['After', app]] : [['After', app], ['Before', legacy]];
    for (const [tag, server] of modes) {
      const { data: { constat: forSubmit } } = await draft(a, reviewedNumber, false);
      await attachPhoto(a, forSubmit.id);
      await call('POST', `/constats/${forSubmit.id}/signature`, a, { side: 'A', revision: 0, points });
      const { data: { constat: ready } } = await call('GET', `/constats/${forSubmit.id}`, a);
      const { data: { constat: forPatch }, headers } = await draft(a, null, false);
      guardFixtureQueries = true;
      try {
        measurements[`guardedSubmit${tag}`].push(await measure(() => submit(a, ready, key(), 200, server)));
        measurements[`guardedRead${tag}`].push(await measure(() =>
          call('GET', `/constats/${forPatch.id}`, a, undefined, 200, server)));
        measurements[`guardedPatch${tag}`].push(await measure(() =>
          call('PATCH', `/constats/${forPatch.id}`, a, { notes: 'Fixture benchmark V4009' }, 200, server,
            { 'if-match': headers.etag })));
        if (tag === 'After') {
          measurements.guardedNotifications.push(await measure(() => call('GET', '/notifications', b)));
        }
      } finally { guardFixtureQueries = false; }
    }
  }
  await c.query('ROLLBACK');
  stage = 'read-only guards benchmark';
  const guardedApp = guard(appProbePool, 'axiora_app', manifest, guardedOperator);
  for (let i = 0; i < 10; i++) {
    measurements.unguardedSelect.push(await measure(() => appProbePool.query('SELECT 1')));
    measurements.guardedSelect.push(await measure(() => guardedApp.query('SELECT 1')));
    measurements.httpTarget.push(await measure(probe));
  }
  console.log(JSON.stringify({ measurements }, null, 2));
} catch (error) {
  console.error(`FAIL ${stage} / ${error.name}${error.code ? ` / SQLSTATE ${error.code}` : ''}`);
  if (error.constraint && /^[a-z0-9_]+$/.test(error.constraint)) console.error(`Constraint ${error.constraint}`);
  if (error.code === 'ERR_ASSERTION' && error.message.startsWith(stage + ':')) console.error(error.message);
  process.exitCode = 1;
} finally {
  await c.query('ROLLBACK').catch(() => {});
  if (identityVerified) {
    try {
      await c.query('BEGIN READ ONLY');
      const result = await c.query('SELECT count(*)::int AS users FROM axiora.users WHERE email_normalized LIKE $1',
        [`${run}-%@example.test`]);
      assert.equal(result.rows[0].users, 0);
      console.log('PASS no synthetic account remained after ROLLBACK');
    } catch {
      console.error('FAIL post-rollback verification');
      process.exitCode = 1;
    } finally { await c.query('ROLLBACK').catch(() => {}); }
  }
  c.release();
  await Promise.all(apps.map(app => app.close()));
  await Promise.all([pool.end(), appProbePool.end()]);
  console.log('Fixture transaction closed with ROLLBACK');
}
