import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import test from 'node:test';
import { buildAppWithAuth } from '../app.js';
import { AuthError, createAuthService, type AuthService } from '../auth.js';
import { createConstatService, constatETag, mainFields, partyFields } from '../constats.js';
import { DraftDatabase } from './constat-fixture.js';

const token = 't'.repeat(43);
const headers = { authorization: `Bearer ${token}` };
const readiness = { query: async () => ({ rowCount: 1 }) };

test('discard uses the authenticated owner, confirms retries and refuses protected constats', async t => {
  const f = setup(); t.after(() => f.app.close());
  const draft = await f.service.create('synthetic-A', {});
  const url = `/constats/${draft.id}`;
  assert.equal((await f.app.inject({ method: 'DELETE', url })).statusCode, 401);
  f.as('synthetic-B');
  assert.equal((await f.app.inject({ method: 'DELETE', url, headers })).statusCode, 404);
  f.as('synthetic-A');
  const row = () => f.db.rows.get(`synthetic-A/${draft.id}`)!;
  for (const [status, approval_status] of [['submitted', 'pending'], ['submitted', 'accepted'], ['submitted', 'approved']]) {
    Object.assign(row(), { status, approval_status });
    assert.equal((await f.app.inject({ method: 'DELETE', url, headers })).statusCode, 409);
  }
  Object.assign(row(), { status: 'draft', approval_status: 'none' });
  assert.equal((await f.app.inject({ method: 'DELETE', url, headers })).statusCode, 204);
  assert.equal((await f.app.inject({ method: 'GET', url, headers })).statusCode, 404);
  assert.equal((await f.app.inject({ method: 'DELETE', url, headers })).statusCode, 204);
  f.as('synthetic-B');
  assert.equal((await f.app.inject({ method: 'DELETE', url, headers })).statusCode, 404);
});

function setup() {
  const db = new DraftDatabase();
  let uid = 'synthetic-A';
  let expired = false;
  let logs = '';
  const auth: AuthService = {
    register: async () => {}, login: async () => { throw new Error(); }, logout: async () => {},
    me: async () => { if (expired) throw new AuthError(401, 'Authentication required');
      return { uid, role: 'user', email: '', email_normalized: '' }; }
  };
  const service = createConstatService(db);
  const app = buildAppWithAuth({ app: readiness, auth: readiness }, auth, { write: value => { logs += value; } }, service);
  return { db, service, app, as: (value: string) => { uid = value; }, expire: () => { expired = true; }, logs: () => logs };
}

test('discard retains audited drafts in storage and hides them from active routes', async t => {
  const f = setup(); t.after(() => f.app.close());
  const draft = await f.service.create('synthetic-A', {});
  const url = `/constats/${draft.id}`;
  const key = `synthetic-A/${draft.id}`;
  f.db.auditedDrafts.add(key);
  f.as('synthetic-B');
  assert.equal((await f.app.inject({ method: 'DELETE', url, headers })).statusCode, 404);
  f.as('synthetic-A');
  for (let attempt = 0; attempt < 2; attempt++) {
    assert.equal((await f.app.inject({ method: 'DELETE', url, headers })).statusCode, 204);
  }
  assert.equal(f.db.rows.get(key)?.status, 'draft');
  assert.equal(f.db.auditedDrafts.has(key), true);
  assert.equal((await f.app.inject({ method: 'GET', url, headers })).statusCode, 410);
  const list = await f.app.inject({ method: 'GET', url: '/constats', headers });
  assert.deepEqual(list.json().constats, []);
  assert.equal((await f.app.inject({ method: 'PATCH', url, headers, payload: { notes: 'test' } })).statusCode, 404);
  assert.equal((await f.app.inject({ method: 'POST', url: url + '/recapture', headers, payload: { kind: 'driver' } })).statusCode, 404);
});

test('HTTP snapshot representation and strong ETag include stored initial capture only', async t => {
  const f=setup();t.after(()=>f.app.close());
  f.db.primaryProfiles.set('synthetic-A',{driver_profile_id:'driver',links_valid:true,driver:{id:'driver',owner_uid:'synthetic-A',
    full_name:'Synthetic driver',verification_status:'unverified',created_at:'2026-01-01T00:00:00.000000Z',updated_at:'2026-01-01T00:00:00.000000Z'}});
  const created=await f.app.inject({method:'POST',url:'/constats',headers,payload:{}});
  assert.equal(created.statusCode,201);
  const draft=created.json().constat;
  assert.equal(draft.is_auto_filled,true);
  assert.equal(Object.hasOwn(draft,'isAutoFilled'),false);
  assert.equal(draft.party_a_profiles.driver_snapshot.fullName,'Synthetic driver');
  assert.equal(created.headers.etag,'"'+createHash('sha256').update(created.body).digest('hex')+'"');
  const get=await f.app.inject({method:'GET',url:`/constats/${draft.id}`,headers});
  assert.equal(get.body,created.body);assert.equal(get.headers.etag,created.headers.etag);
  // Isolate the stored snapshot's contribution to the representation hash.
  const changed=structuredClone(draft);changed.party_a_profiles.driver_snapshot.fullName='Other synthetic value';
  assert.notEqual(constatETag(changed),created.headers.etag);
  assert.notEqual(constatETag({...draft,is_auto_filled:false}),created.headers.etag);
});

test('create/read/list/patch ordinary draft and form A/B without workflow markers', async t => {
  const f = setup(); t.after(() => f.app.close());
  const created = await f.app.inject({ method: 'POST', url: '/constats', headers, payload: {
    notes: "synthetic ' SQL-looking note", official_form: { has_injuries: true,
      party_a: { driver_first_name: 'Synthetic A', insurance_valid_from: '2026-01-01', insurance_valid_to: '2026-12-31' },
      party_b: { plate_number: 'SYNTHETIC-B' } }
  } });
  assert.equal(created.statusCode, 201, created.body);
  const draft = created.json().constat;
  assert.equal(draft.is_auto_filled, false);
  assert.equal(created.headers.location, `/constats/${draft.id}`);
  assert.equal(created.headers['cache-control'], 'no-store');
  assert.equal(draft.status, 'draft'); assert.equal(draft.approval_status, 'none');
  assert.equal(draft.current_revision, 0);
  const key = `synthetic-A/${draft.id}`;
  assert.equal(f.db.parties.get(`${key}/A`)?.user_uid, 'synthetic-A');
  assert.equal(f.db.parties.get(`${key}/B`)?.user_uid, null);
  const initial = structuredClone(f.db.revisions.get(key));
  assert.equal(initial?.hash, createHash('sha256').update(initial?.content as string).digest('hex'));
  const get = await f.app.inject({ method: 'GET', url: `/constats/${draft.id}`, headers });
  assert.equal(get.statusCode, 200);
  assert.equal(get.json().constat.official_form.party_b.plate_number, 'SYNTHETIC-B');
  const patch = await f.app.inject({ method: 'PATCH', url: `/constats/${draft.id}`, headers: { ...headers, 'if-match': constatETag(draft) },
    payload: { notes: null, latitude: 0, longitude: 0, official_form: { party_a: { observations: 'synthetic change' }, sketch: [{ x: 0.2, y: 1, startsStroke: true }] } } });
  assert.equal(patch.statusCode, 200, patch.body);
  assert.equal(patch.json().constat.notes, null);
  assert.equal(patch.json().constat.version, draft.version + 1);
  assert.equal(patch.json().constat.official_form.party_a.driver_first_name, 'Synthetic A');
  assert.deepEqual(f.db.revisions.get(key), initial);
  assert.equal((await f.app.inject({ method: 'GET', url: '/constats?limit=1&offset=0', headers })).json().constats.length, 1);
  assert.equal(f.db.queries.some(q => q.text.includes("synthetic ' SQL-looking note")), false);
});

test('cross-user reads and writes return 404, and lists stay owner-scoped', async t => {
  const f = setup(); t.after(() => f.app.close());
  const a = await f.service.create('synthetic-A', { notes: 'private draft' });
  await f.service.create('synthetic-B', {});
  f.as('synthetic-B');
  for (const method of ['GET', 'PATCH'] as const) {
    const r = await f.app.inject({ method, url: `/constats/${a.id}`, headers, ...(method === 'PATCH' ? { payload: { notes: 'attack' } } : {}) });
    assert.equal(r.statusCode, 404); assert.deepEqual(r.json(), { error: 'Constat not found' });
  }
  const list = await f.app.inject({ method: 'GET', url: '/constats', headers });
  assert.equal(list.json().constats.length, 1);
  assert.notEqual(list.json().constats[0].id, a.id);
  assert.equal((await f.app.inject({ method: 'GET', url: '/constats/missing', headers })).statusCode, 404);
  assert.equal(f.db.rows.get(`synthetic-A/${a.id}`)?.notes, 'private draft');
});

test('every endpoint rejects missing, malformed and expired sessions before business SQL', async t => {
  const f = setup(); t.after(() => f.app.close());
  for (const expired of [false, true]) {
    if (expired) f.expire();
    for (const [method, url] of [['POST', '/constats'], ['GET', '/constats'], ['GET', '/constats/id'], ['PATCH', '/constats/id']] as const) {
      const r = await f.app.inject({ method, url, headers: expired ? headers : {}, ...(['POST', 'PATCH'].includes(method) ? { payload: {} } : {}) });
      assert.equal(r.statusCode, 401);
    }
  }
  assert.equal(f.db.queries.length, 0);
});

test('strict allowlists reject ownership, administrative and workflow fields at every level', async t => {
  const f = setup(); t.after(() => f.app.close());
  const inputs = [
    ...['party_a_profiles', 'profile_owner_uid', 'driver_profile_id', 'vehicle_profile_id', 'insurance_profile_id',
      'driver_snapshot', 'vehicle_snapshot', 'insurance_snapshot', 'driverSnapshot', 'vehicleSnapshot', 'insuranceSnapshot',
      'confirmed_by', 'confirmed_at', 'completed_by'].map(key => ({ [key]: {} })),
    ...['owner_uid', 'id', 'role', 'status', 'approval_status', 'submitted_at', 'current_revision', 'schema_version', 'version', 'reference_number', 'client_request_id', 'is_auto_filled'].map(key => ({ [key]: 'submitted' })),
    { official_form: { owner_uid: 'synthetic-B' } }, { official_form: { party_a: { user_uid: 'synthetic-B' } } },
    { official_form: { party_b: { confirmed_at: '2026-01-01' } } },
    { official_form: { party_a: { driver_snapshot: {} } } },
    [], null, { notes: 123 }, { official_form: { has_injuries: 'true' } },
    { accident_at: 'invalid-date' }, { latitude: 91, longitude: 0 }, { notes: '\u0000' },
    { official_form: { party_a: { license_issue_date: '2026-02-30' } } },
    { official_form: { sketch: [{ x: null, y: 0 }] } },
    { official_form: { sketch: [{ x: 0, y: 2 }] } },
    { official_form: { sketch: Array.from({ length: 2001 }, () => ({ x: 0, y: 0 })) } }
  ];
  for (const payload of inputs) for (const method of ['POST', 'PATCH'] as const) {
    const r = await f.app.inject({ method, url: method === 'POST' ? '/constats' : '/constats/id', headers: { ...headers, 'content-type': 'application/json' }, payload: JSON.stringify(payload) });
    assert.equal(r.statusCode, 400, `${JSON.stringify(payload).slice(0, 100)}: ${r.body}`);
  }
  assert.equal(f.db.queries.length, 0);
  for (const payload of ['{"notes":', JSON.stringify({ notes: 'x'.repeat(140000) })]) {
    const r = await f.app.inject({ method: 'POST', url: '/constats', headers: { ...headers, 'content-type': 'application/json' }, payload });
    assert.ok([400, 413].includes(r.statusCode));
  }
  for (const url of ['/constats?owner_uid=synthetic-B', '/constats?limit=101', '/constats?offset=-1', '/constats/id?role=admin']) {
    assert.equal((await f.app.inject({ method: 'GET', url, headers })).statusCode, 400);
  }
});

test('merged constraints reject partial coordinates and reversed insurance dates with rollback', async t => {
  const f = setup(); t.after(() => f.app.close());
  const a = await f.service.create('synthetic-A', { latitude: 1, longitude: 2, official_form: { party_a: { insurance_valid_from: '2026-06-01' } } });
  for (const payload of [{ latitude: null }, { official_form: { party_a: { insurance_valid_to: '2026-01-01' } } },
    { official_form: { party_b: { initial_impact_x: 0.5 } } }]) {
    const r = await f.app.inject({ method: 'PATCH', url: `/constats/${a.id}`, headers: { ...headers, 'if-match': constatETag(a) }, payload });
    assert.equal(r.statusCode, 400);
    assert.equal(f.db.queries.at(-1)?.text, 'ROLLBACK');
  }
  assert.equal(f.db.rows.get(`synthetic-A/${a.id}`)?.version, a.version);
});

test('creation validates paired coordinates before any INSERT', async t => {
  const f = setup(); t.after(() => f.app.close());
  for (const payload of [{ latitude: 1 }, { official_form: { party_a: { initial_impact_y: 0 } } },
    { official_form: { party_b: { insurance_valid_from: '2026-12-31', insurance_valid_to: '2026-01-01' } } }]) {
    const r = await f.app.inject({ method: 'POST', url: '/constats', headers, payload });
    assert.equal(r.statusCode, 400);
  }
  assert.equal(f.db.queries.some(q => q.text.startsWith('INSERT')), false);
});

for (const change of [{ status: 'submitted' }, { approval_status: 'accepted' }, { approval_status: 'rejected' },
  { approval_status: 'pending' }, { approval_status: 'correction' }, { finalized: true }]) {
  test(`non-editable state ${JSON.stringify(change)} blocks all child writes`, async () => {
    const db = new DraftDatabase(); const service = createConstatService(db);
    const draft = await service.create('synthetic-A', {});
    Object.assign(db.rows.get(`synthetic-A/${draft.id}`)!, change);
    const before = JSON.stringify([...db.parties]);
    await assert.rejects(() => service.patch('synthetic-A', String(draft.id), { official_form: { complementary: { reportNumber: 'forbidden' }, witnesses: [], party_a: { circumstance_ids: ['PARKED'] } } }), { statusCode: 409 });
    assert.equal(JSON.stringify([...db.parties]), before);
    assert.match(db.queries.find(q => q.text.includes('FOR UPDATE'))!.text, /owner_uid = \$1 AND id = \$2/);
  });
}

for (const statement of ['constat_parties ', 'official_forms ', 'official_form_parties ', 'constat_revisions', 'COMMIT']) {
  test(`creation failure at ${statement} rolls back complete aggregate`, async () => {
    const db = new DraftDatabase(); db.fail = statement;
    await assert.rejects(() => createConstatService(db).create('synthetic-A', {}), { statusCode: 500, message: 'Constats unavailable' });
    assert.equal(db.rows.size, 0); assert.equal(db.forms.size, 0); assert.equal(db.parties.size, 0); assert.equal(db.revisions.size, 0);
    assert.equal(db.queries.at(-1)?.text, 'ROLLBACK'); assert.equal(db.releases, 1);
  });
}

test('patch failure after parent update restores aggregate and suppresses sensitive errors in logs', async t => {
  const f = setup(); t.after(() => f.app.close());
  const draft = await f.service.create('synthetic-A', { notes: 'original' });
  f.db.fail = 'UPDATE axiora.official_form_parties';
  const r = await f.app.inject({ method: 'PATCH', url: `/constats/${draft.id}`, headers: { ...headers, 'if-match': constatETag(draft) },
    payload: { notes: 'synthetic-private-payload', official_form: { party_a: { observations: 'new' } } } });
  assert.equal(r.statusCode, 500); assert.deepEqual(r.json(), { error: 'Constats unavailable' });
  assert.equal(f.db.rows.get(`synthetic-A/${draft.id}`)?.notes, 'original');
  assert.equal(f.db.rows.get(`synthetic-A/${draft.id}`)?.version, draft.version);
  assert.equal(f.logs().includes('synthetic-private'), false); assert.equal(f.logs().includes(token), false);
});

test('connection failure is generic; failed rollback discards the connection', async () => {
  await assert.rejects(() => createConstatService({ connect: async () => { throw new Error('private'); } }).get('A', 'id'), { statusCode: 500 });
  const db = new DraftDatabase(); db.fail = 'constat_parties '; db.failRollback = true;
  await assert.rejects(() => createConstatService(db).create('synthetic-A', {}), { statusCode: 500 });
  assert.equal(db.discarded, true);
});

test('expired real auth service boundary cannot reach business SQL', async t => {
  const db = new DraftDatabase();
  let sessionSql = '';
  const auth = createAuthService({ connect: async () => ({ query: async sql => { sessionSql = sql; return { rows: [], rowCount: 0 }; }, release() {} }) }, { hash: async () => 'dummy', verify: async () => false });
  const app = buildAppWithAuth({ app: readiness, auth: readiness }, auth, { write() {} }, createConstatService(db));
  t.after(() => app.close());
  assert.equal((await app.inject({ method: 'POST', url: '/constats', headers, payload: {} })).statusCode, 401);
  assert.match(sessionSql, /expires_at > clock_timestamp\(\)/); assert.match(sessionSql, /revoked_at IS NULL/);
  assert.equal(db.queries.length, 0);
});

test('SQL capture covers every whitelisted column with bound values', async () => {
  const db = new DraftDatabase(); const service = createConstatService(db);
  const main = Object.fromEntries(Object.keys(mainFields).map(key => [key, key === 'accident_at' ? '2026-01-01T00:00:00Z' : ['latitude', 'longitude'].includes(key) ? 0 : 'synthetic']));
  const party = Object.fromEntries(Object.keys(partyFields).map(key => [key, ['signature','circumstance_ids'].includes(key) ? [] : key.includes('impact_') ? 0 : key.includes('date') || key.startsWith('insurance_valid_') ? '2026-01-01' : 'synthetic']));
  const draft = await service.create('synthetic-A', { ...main, official_form: { has_injuries: false, has_other_material_damage: false, sketch: [], party_a: party, party_b: party } });
  await service.patch('synthetic-A', String(draft.id), { notes: 'updated' }, constatETag(draft));
  await service.list('synthetic-A', 50, 0); await service.get('synthetic-A', String(draft.id));
  assert.ok(db.queries.every(q => !q.text.includes('synthetic-A')));
});

test('strong ETag covers exact POST GET PATCH bytes and nested changes without encoding',async t=>{
  const f=setup();t.after(()=>f.app.close());
  const post=await f.app.inject({method:'POST',url:'/constats',headers,payload:{notes:'été 🚗',official_form:{party_a:{observations:'ligne\n"texte"'}}}});
  const id=post.json().constat.id;
  const hash=(body:string)=>'"'+createHash('sha256').update(body,'utf8').digest('hex')+'"';
  assert.equal(post.headers.etag,hash(post.body));assert.match(String(post.headers.etag),/^"[a-f0-9]{64}"$/);
  const get=await f.app.inject({method:'GET',url:`/constats/${id}`,headers:{...headers,'accept-encoding':'gzip'}});
  assert.equal(get.body,post.body);assert.equal(get.headers.etag,post.headers.etag);assert.equal(get.headers['content-encoding'],undefined);
  const patch=await f.app.inject({method:'PATCH',url:`/constats/${id}`,headers:{...headers,'if-match':String(get.headers.etag)},payload:{official_form:{party_b:{observations:'nested'}}}});
  assert.equal(patch.statusCode,200);assert.equal(patch.headers.etag,hash(patch.body));assert.notEqual(patch.headers.etag,get.headers.etag);
  const latest=await f.app.inject({method:'GET',url:`/constats/${id}`,headers});
  assert.equal(latest.body,patch.body);assert.equal(latest.headers.etag,patch.headers.etag);
});
for(const [name,header,status] of [
 ['missing',undefined,428],['stale','"old"',412],['weak','W/"opaque"',412],['foreign','"another-resource"',412],
 ['unquoted','abc',400],['wildcard','*',400],['list','"one", "two"',400],['empty','',400],
 ['bad weak','w/"opaque"',400],['oversize','"'+'x'.repeat(513)+'"',400]
] as const)test(`If-Match ${name}: ${status}, no SQL mutation`,async t=>{
 const f=setup();t.after(()=>f.app.close());const draft=await f.service.create('synthetic-A',{});
 const snapshot=()=>JSON.stringify([f.db.rows,f.db.forms,f.db.parties,f.db.revisions].map(m=>[...m]));const before=snapshot();f.db.queries.length=0;
 const r=await f.app.inject({method:'PATCH',url:`/constats/${draft.id}`,headers:{...headers,...(header===undefined?{}:{'if-match':header})},payload:{notes:'forbidden',official_form:{party_a:{observations:'forbidden'}}}});
 assert.equal(r.statusCode,status);assert.equal(r.headers.etag,undefined);assert.equal(r.headers['cache-control'],'no-store');assert.equal(snapshot(),before);
 assert.ok(!f.db.queries.some(q=>/^(UPDATE|INSERT)/.test(q.text)));assert.ok(f.db.queries[1].text.includes('FOR UPDATE'));assert.equal(f.db.queries.at(-1)?.text,'ROLLBACK');
});
test('nested data invalidates ETag independently of parent version and matching weak tag fails',async t=>{
 const f=setup();t.after(()=>f.app.close());const draft=await f.service.create('synthetic-A',{});const tag=constatETag(draft);
 f.db.parties.get(`synthetic-A/${draft.id}/B`)!.observations='changed';
 await assert.rejects(f.service.patch('synthetic-A',String(draft.id),{notes:'forbidden'},tag),{statusCode:412});
 const current=await f.service.get('synthetic-A',String(draft.id));
 await assert.rejects(f.service.patch('synthetic-A',String(draft.id),{notes:'forbidden'},'W/'+constatETag(current)),{statusCode:412});
 assert.equal(f.db.rows.get(`synthetic-A/${draft.id}`)?.version,draft.version);
});
test('ownership and editability precede preconditions without ETag leakage',async t=>{
 const f=setup();t.after(()=>f.app.close());const draft=await f.service.create('synthetic-A',{});f.as('synthetic-B');
 for(const id of [String(draft.id),'missing'])for(const value of [undefined,'*',constatETag(draft)]){
  const r=await f.app.inject({method:'PATCH',url:`/constats/${id}`,headers:{...headers,...(value?{'if-match':value}:{})},payload:{notes:'x'}});
  assert.equal(r.statusCode,404);assert.equal(r.headers.etag,undefined);
 }
 f.as('synthetic-A');f.db.rows.get(`synthetic-A/${draft.id}`)!.finalized=true;
 const closed=await f.app.inject({method:'PATCH',url:`/constats/${draft.id}`,headers,payload:{notes:'x'}});
 assert.equal(closed.statusCode,409);assert.equal(closed.headers.etag,undefined);
});

test('extended form round trip, partial merge, explicit nulls and empty collections',async t=>{
 const f=setup();t.after(()=>f.app.close());
 const post=await f.app.inject({method:'POST',url:'/constats',headers,payload:{latitude:-90,longitude:180,official_form:{
  party_a:{circumstance_ids:['TURNING_LEFT','PARKED'],insurance_valid_from:'2026-01-01',insurance_valid_to:'2026-12-31'},
  party_b:{circumstance_ids:['REVERSING'],plate_number:'TEST',company_name:'Synthetic',insurance_number:'TEST'},
  witnesses:[{name:'Synthetic witness',address:'Synthetic address',phone_number:'00000000',passenger_of:'B'},{}],
  complementary:{detailedAccidentCircumstances:'Synthetic circumstances',policeIntervened:true,authorityStation:'TEST',reportNumber:'TEST',
   isHabitualDriver:null,driverDateOfBirth:'2000-01-01',declarationDate:'2026-01-01',insuredSignature:[{x:0,y:1}],
   habitualDriverDetails:{description:'before'},expertiseDetails:{description:'retained'}}}}});
 assert.equal(post.statusCode,201);const id=post.json().constat.id;const form=post.json().constat.official_form;
 assert.deepEqual(form.party_a.circumstance_ids,['PARKED','TURNING_LEFT']);assert.deepEqual(form.party_b.circumstance_ids,['REVERSING']);
 assert.equal(form.witnesses[1].passenger_of,'none');assert.equal(form.witnesses[0].phone_number,'00000000');
 const initial=JSON.stringify([...f.db.revisions]);
 const patch=await f.app.inject({method:'PATCH',url:`/constats/${id}`,headers:{...headers,'if-match':String(post.headers.etag)},payload:{latitude:null,longitude:null,official_form:{
  party_a:{circumstance_ids:[],insured_phone_number:null},witnesses:[],complementary:{authorityStation:null,isHabitualDriver:false,
   driverDateOfBirth:null,habitualDriverDetails:{description:null}}}}});
 assert.equal(patch.statusCode,200);const updated=patch.json().constat.official_form;
 assert.deepEqual(updated.witnesses,[]);assert.deepEqual(updated.party_a.circumstance_ids,[]);assert.deepEqual(updated.party_b.circumstance_ids,['REVERSING']);
 assert.equal(updated.complementary.reportNumber,'TEST');assert.equal(updated.complementary.authorityStation,null);
 assert.equal(updated.complementary.driverDateOfBirth,null);assert.equal(updated.complementary.isHabitualDriver,false);
 assert.equal(updated.complementary.habitualDriverDetails.description,null);assert.equal(updated.complementary.expertiseDetails.description,'retained');
 assert.notEqual(patch.headers.etag,post.headers.etag);assert.equal(JSON.stringify([...f.db.revisions]),initial);
 const get=await f.app.inject({method:'GET',url:`/constats/${id}`,headers});assert.equal(get.body,patch.body);assert.equal(get.headers.etag,patch.headers.etag);
});
for(const [name,form] of Object.entries({
 unknownCircumstance:{party_a:{circumstance_ids:['UNKNOWN']}},duplicateCircumstance:{party_b:{circumstance_ids:['PARKED','PARKED']}},
 nullCircumstance:{party_a:{circumstance_ids:null}},nullWitnesses:{witnesses:null},badWitnessSide:{witnesses:[{passenger_of:'C'}]},
 witnessWorkflow:{witnesses:[{owner_uid:'other'}]},tooManyWitnesses:{witnesses:Array.from({length:101},()=>({}))},
 badComplementDate:{complementary:{driverDateOfBirth:'2026-02-30'}},badComplementBool:{complementary:{policeIntervened:null}},
 complementWorkflow:{complementary:{status:'submitted'}},badDetails:{complementary:{expertiseDetails:{verified:true}}},
 ambiguousOwner:{party_a:{owner_details:{name:'unknown contract'}}},ambiguousInjuries:{complementary:{injuredPeople:[{name:'unspecified'}]}}
}))test(`extended form rejects ${name} without writes`,async t=>{
 const f=setup();t.after(()=>f.app.close());
 for(const method of ['POST','PATCH'] as const){
 const r=await f.app.inject({method,url:method==='POST'?'/constats':'/constats/id',headers,payload:{official_form:form}});
 assert.equal(r.statusCode,400);assert.equal(r.headers.etag,undefined);
 }
 assert.equal(f.db.queries.length,0);
});
test('extended collection failures roll back parent, JSON and membership writes',async()=>{
 for(const fragment of ['INSERT INTO axiora.constat_party_circumstances','INSERT INTO axiora.constat_witnesses']){
  const db=new DraftDatabase();const service=createConstatService(db);const draft=await service.create('A',{official_form:{party_a:{circumstance_ids:['PARKED']},witnesses:[{name:'before'}],complementary:{reportNumber:'before'}}});
  const snapshot=()=>JSON.stringify([db.rows,db.forms,db.parties,db.revisions,db.circumstances,db.witnesses].map(m=>[...m]));const before=snapshot();db.fail=fragment;
  await assert.rejects(service.patch('A',String(draft.id),{notes:'rollback',official_form:{party_a:{circumstance_ids:['REVERSING']},witnesses:[{name:'after'}],complementary:{reportNumber:'after'}}},constatETag(draft)),{statusCode:500});
  assert.equal(snapshot(),before);
 }
});


test('creation failures in extended collections leave no partial aggregate',async()=>{
 for(const fragment of ['INSERT INTO axiora.constat_party_circumstances','INSERT INTO axiora.constat_witnesses']){
  const db=new DraftDatabase();db.fail=fragment;
  await assert.rejects(createConstatService(db).create('A',{official_form:{party_a:{circumstance_ids:['PARKED']},witnesses:[{name:'synthetic'}]}}),{statusCode:500});
  assert.ok([db.rows,db.forms,db.parties,db.revisions,db.circumstances,db.witnesses].every(m=>m.size===0));
 }
});

test('legacy owner and injured data survive independent partial patches; replacement is explicit',async t=>{
 const f=setup();t.after(()=>f.app.close());const d=await f.service.create('synthetic-A',{});const key=`synthetic-A/${d.id}`,url=`/constats/${d.id}`;
 const owner={legacy:{retained:true}},people=[{description:'synthetic',legacy:{retained:true}}];
 f.db.parties.get(`${key}/A`)!.owner_details=owner;f.db.parties.get(`${key}/B`)!.owner_details=owner;
 f.db.forms.get(key)!.complementary={injuredPeople:people,legacyRoot:{retained:true}};
 const get=()=>f.app.inject({method:'GET',url,headers});let current=await get();
 for(const form of [{has_injuries:false},{complementary:{}},{party_a:{}},{complementary:{reportNumber:null}}]){
 const r=await f.app.inject({method:'PATCH',url,headers:{...headers,'if-match':String(current.headers.etag)},payload:{official_form:form}});
 assert.equal(r.statusCode,200);const result=r.json().constat.official_form;
 assert.deepEqual(result.party_a.owner_details,owner);assert.deepEqual(result.party_b.owner_details,owner);
 assert.deepEqual(result.complementary.injuredPeople,people);assert.deepEqual(result.complementary.legacyRoot,{retained:true});current=r;
 }
 const snapshot=JSON.stringify([...f.db.forms,...f.db.rows,...f.db.parties]);
 const rejected=await f.app.inject({method:'PATCH',url,headers:{...headers,'if-match':String(current.headers.etag)},payload:{official_form:{complementary:{injuredPeople:[{description:'replacement'}]}}}});
 assert.equal(rejected.statusCode,409);assert.equal(JSON.stringify([...f.db.forms,...f.db.rows,...f.db.parties]),snapshot);
 const clear=await f.app.inject({method:'PATCH',url,headers:{...headers,'if-match':String(current.headers.etag)},payload:{official_form:{complementary:{injuredPeople:[]}}}});
 assert.equal(clear.statusCode,200);assert.deepEqual(clear.json().constat.official_form.complementary.injuredPeople,[]);assert.notEqual(clear.headers.etag,current.headers.etag);
 f.as('synthetic-B');const denied=await get();assert.equal(denied.statusCode,404);assert.equal(denied.headers.etag,undefined);
});

test('injured fields roundtrip and replacement/null text preserve ETag, ownership and rollback rules',async t=>{
 const f=setup();t.after(()=>f.app.close());const people=[{firstName:'Synthetic',lastName:'Example',description:'synthetic',address:'synthetic',injuryDetails:'synthetic',careFacility:'synthetic'},{}];
 const post=await f.app.inject({method:'POST',url:'/constats',headers,payload:{official_form:{has_injuries:true,complementary:{injuredPeople:people}}}});
 assert.equal(post.statusCode,201);assert.deepEqual(post.json().constat.official_form.complementary.injuredPeople,people);const url=`/constats/${post.json().constat.id}`;
 const rev=JSON.stringify([...f.db.revisions]);
 const patched=await f.app.inject({method:'PATCH',url,headers:{...headers,'if-match':String(post.headers.etag)},payload:{official_form:{has_injuries:false,complementary:{injuredPeople:[{firstName:null}]}}}});
 assert.equal(patched.statusCode,200);assert.deepEqual(patched.json().constat.official_form.complementary.injuredPeople,[{firstName:null}]);assert.notEqual(patched.headers.etag,post.headers.etag);
 const get=await f.app.inject({method:'GET',url,headers});assert.equal(get.body,patched.body);assert.equal(get.headers.etag,patched.headers.etag);
 const before=JSON.stringify([...f.db.rows,...f.db.forms]);
 for(const [tag,status] of [[undefined,428],[post.headers.etag,412]] as const){
 const r=await f.app.inject({method:'PATCH',url,headers:{...headers,...(tag?{'if-match':String(tag)}:{})},payload:{official_form:{complementary:{injuredPeople:[]}}}});
 assert.equal(r.statusCode,status);assert.equal(JSON.stringify([...f.db.rows,...f.db.forms]),before);
 }
 f.as('synthetic-B');assert.equal((await f.app.inject({method:'PATCH',url,headers:{...headers,'if-match':String(get.headers.etag)},payload:{official_form:{complementary:{injuredPeople:[]}}}})).statusCode,404);f.as('synthetic-A');
 f.db.fail='UPDATE axiora.official_form_parties';const failed=await f.app.inject({method:'PATCH',url,headers:{...headers,'if-match':String(get.headers.etag)},payload:{official_form:{complementary:{injuredPeople:[{description:'synthetic-private-medical'}]},party_a:{observations:'fail'}}}});
 assert.equal(failed.statusCode,500);assert.equal(JSON.stringify([...f.db.rows,...f.db.forms]),before);assert.equal(f.logs().includes('synthetic-private-medical'),false);assert.equal(f.logs().includes(token),false);assert.equal(JSON.stringify([...f.db.revisions]),rev);
});
for(const [name,form] of Object.entries({
 nullPeople:{complementary:{injuredPeople:null}},objectPeople:{complementary:{injuredPeople:{}}},nullPerson:{complementary:{injuredPeople:[null]}},arrayPerson:{complementary:{injuredPeople:[[]]}},
 numberText:{complementary:{injuredPeople:[{firstName:1}]}},objectText:{complementary:{injuredPeople:[{careFacility:{}}]}},unknownPerson:{complementary:{injuredPeople:[{verified:true}]}},
 nulText:{complementary:{injuredPeople:[{description:'\u0000'}]}},longText:{complementary:{injuredPeople:[{description:'x'.repeat(4001)}]}},
 nullOwner:{party_a:{owner_details:null}},emptyOwner:{party_a:{owner_details:{}}},flutterOwner:{party_b:{owner:{}}}
}))test(`owner/injured rejects ${name} before SQL`,async t=>{
 const f=setup();t.after(()=>f.app.close());for(const method of ['POST','PATCH'] as const){const r=await f.app.inject({method,url:method==='POST'?'/constats':'/constats/id',headers,payload:{official_form:form}});assert.equal(r.statusCode,400);assert.equal(r.headers.etag,undefined);}assert.equal(f.db.queries.length,0);
});

test('incomplete injured Drafts and more than 100 empty records have no new business obligation',async t=>{
 const f=setup();t.after(()=>f.app.close());for(const injuredPeople of [[],Array.from({length:101},()=>({}))]){
 const r=await f.app.inject({method:'POST',url:'/constats',headers,payload:{official_form:{has_injuries:true,complementary:{injuredPeople}}}});
 assert.equal(r.statusCode,201);assert.deepEqual(r.json().constat.official_form.complementary.injuredPeople,injuredPeople);
 }
});
