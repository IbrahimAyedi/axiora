// Deliberately outside src/test and never imported by npm test. No automatic provisioning/teardown.
import assert from 'node:assert/strict';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { Pool } from 'pg';
import { readFile, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { target, sandbox, loadManifest, guardedPool } from './safety.mjs';

async function main() {
  // Must precede imports of application modules (which can load production .env).
  const manifest = await loadManifest(process.argv.slice(2), process.env);
  const runId = randomUUID();
  let passed = 0;
  const historical = new Map();
  let baselineCounts;
  let primaryConcurrencyAvailable = false;
  const raw = [];
  let app;
  const make = (role, password) => {
    const pool = new Pool({ ...target, user: role, password, max: 6, ssl: false,
      options: '-c search_path=pg_catalog,public',
      connectionTimeoutMillis: 3000, statement_timeout: 5000, idle_in_transaction_session_timeout: 15000,
      application_name: 'axiora-disposable-constats-it' });
    raw.push(pool); return pool;
  };
  const operator = guardedPool(make('axiora_it_operator', process.env.AXIORA_IT_OPERATOR_PASSWORD), 'axiora_it_operator', manifest, true);
  try {
    const control = await operator.connect();
    try {

      const roles = await control.query(`SELECT rolname, rolsuper, rolcreaterole, rolcreatedb, rolbypassrls,
        EXISTS (SELECT 1 FROM pg_auth_members WHERE member = r.oid) AS membership
        FROM pg_roles r WHERE rolname IN ('axiora_app','axiora_auth')`);
      assert.equal(roles.rowCount, 2);
      for (const r of roles.rows) assert.ok(!r.rolsuper && !r.rolcreaterole && !r.rolcreatedb && !r.rolbypassrls && !r.membership);
      const acl = await control.query(`SELECT
        has_column_privilege('axiora_app','axiora.users','role','UPDATE') AS app_role,
        has_column_privilege('axiora_auth','axiora.users','role','INSERT') AS auth_role,
        has_table_privilege('axiora_app','axiora.auth_credentials','SELECT') AS app_secrets,
        has_table_privilege('axiora_app','axiora.constats','DELETE') AS app_delete`);
      assert.ok(Object.values(acl.rows[0]).every(v => v === false));
      const triggers = await control.query(`SELECT tgname, tgenabled FROM pg_trigger
        WHERE tgrelid IN ('axiora.constats'::regclass,'axiora.constat_parties'::regclass,
          'axiora.constat_revisions'::regclass,'axiora.official_forms'::regclass,'axiora.official_form_parties'::regclass,'axiora.constat_party_circumstances'::regclass,'axiora.constat_witnesses'::regclass)`);
      for (const name of ['constats_transition','constat_aggregate_check','party_aggregate_check',
        'constat_revisions_immutable','official_forms_lock','official_form_parties_lock','constat_party_circumstances_lock','constat_witnesses_lock']) {
        assert.ok(triggers.rows.some(r => r.tgname === name && r.tgenabled === 'O'));
      }
      // Snapshot every historical application row without printing identities/tokens.
      const tables = await control.query(`SELECT tablename FROM pg_tables WHERE schemaname = 'axiora'`);
      assert.ok(tables.rowCount > 20);
      for (const { tablename } of tables.rows) {
        const quoted = '"' + tablename.replaceAll('"', '""') + '"';
        const rows = await control.query(`SELECT row_to_json(t)::text AS value FROM axiora.${quoted} t`);
        historical.set(quoted, rows.rows.map(r => r.value));
      }
      baselineCounts = { sessions: historical.get('"auth_sessions"').length, constats: historical.get('"constats"').length,
        drivers: historical.get('"driver_profiles"').length };
      // The absent-row concurrency probe commits a new singleton fixture once.
      // Subsequent general regressions must preserve it, not overwrite history.
      primaryConcurrencyAvailable = (await control.query(`SELECT count(*)::int total FROM axiora.user_primary_profiles p
        JOIN axiora.users u ON u.uid=p.owner_uid WHERE u.email_normalized=$1`,['synthetic-b@axiora.invalid'])).rows[0].total === 0;
      // Schema-only restore omitted V005 reference DATA. Copy only its reviewed 17 literal rows,
      // never execute migration SQL or touch an existing reference row.
      const source = await readFile(new URL('../../../docs/migration/sql/V005__reference_indexes_triggers.sql',import.meta.url),'utf8');
      const refs = [...source.matchAll(/^ \('([A-Z_]+)',(\d+),'((?:[^']|'')*)'\)[,;]/gm)]
        .map(m=>({code:m[1],sort_order:Number(m[2]),label_fr:m[3].replaceAll("''", "'")}));
      assert.equal(refs.length,17);
      const existing = (await control.query('SELECT code,sort_order,label_fr FROM axiora.circumstances ORDER BY sort_order')).rows;
      if (existing.length === 0) {
        await control.query('BEGIN');
        try {
          for (const row of refs) await control.query('INSERT INTO axiora.circumstances(code,sort_order,label_fr) VALUES($1,$2,$3)',[row.code,row.sort_order,row.label_fr]);
          await control.query('COMMIT');
        } catch (e) { await control.query('ROLLBACK'); throw e; }
      } else assert.deepEqual(existing,refs,'Reference data mismatch: stop without altering it');
      assert.deepEqual((await control.query('SELECT code,sort_order,label_fr FROM axiora.circumstances ORDER BY sort_order')).rows,refs);
    } finally { control.release(); }

    const business = guardedPool(make('axiora_app', process.env.AXIORA_IT_APP_PASSWORD), 'axiora_app', manifest, false, () => operator.query('SELECT 1'));
    const authPool = guardedPool(make('axiora_auth', process.env.AXIORA_IT_AUTH_PASSWORD), 'axiora_auth', manifest, false, () => operator.query('SELECT 1'));
    const { createAuthService } = await import('../../dist/auth.js');
    const { createConstatService, constatETag } = await import('../../dist/constats.js');
    const { buildAppWithAuth } = await import('../../dist/app.js');
    const { createProfileService } = await import('../../dist/profiles.js');
    const auth = createAuthService(authPool);
    const service = createConstatService(business);
    app = buildAppWithAuth({ app: business, auth: authPool }, auth, { write() {} }, service, createProfileService(business));
    const request = async (method, url, token, payload, match = 'auto') => {
      if (method === 'PATCH' && match === 'auto' && token) {
        const current = await app.inject({method:'GET',url,headers:{authorization:`Bearer ${token}`}});
        match = current.headers.etag ?? null;
      }
      return app.inject({ method, url,
        headers: {...(token ? {authorization:`Bearer ${token}`} : {}),
          ...(method === 'PATCH' && match !== null && match !== undefined && match !== 'auto' ? {'if-match':match} : {})},
        ...(payload === undefined ? {} : {payload}) });
    };
    const check = async (name, fn) => {
      try { await fn(); passed++; process.stdout.write(`PASS ${name}\n`); }
      catch (e) { process.stderr.write(`FAIL ${name}\n`); throw e; }
    };
    const emptyHash = createHash('sha256').update('{}').digest('hex');
    const accounts = [];
    await check('existing two ordinary users and run-isolated fixture sessions', async () => {
      const users = await operator.query('SELECT uid,email_normalized,role,auth_version FROM axiora.users ORDER BY email_normalized');
      assert.equal(users.rowCount,2);
      assert.deepEqual(users.rows.map(u => u.email_normalized), ['synthetic-a@axiora.invalid','synthetic-b@axiora.invalid']);
      for (const user of users.rows) {
        assert.equal(user.role,'user');
        const token = randomBytes(32).toString('base64url');
        await operator.query(`INSERT INTO axiora.auth_sessions(id,user_uid,refresh_hash,family_id,expires_at,auth_version)
          VALUES($1,$2,$3,$4,clock_timestamp()+interval '1 hour',$5)`,
          [randomUUID(),user.uid,createHash('sha256').update(token).digest('hex'),runId,user.auth_version]);
        accounts.push({uid:user.uid,token});
      }
    });
    const [a, b] = accounts;
    assert.ok(a.token && b.token);
    const create = async (who, payload = {}) => {
      const r = await request('POST', '/constats', who.token, payload);
      assert.equal(r.statusCode, 201);
      assert.equal(r.headers.etag, '"'+createHash('sha256').update(r.body,'utf8').digest('hex')+'"');
      const get = await request('GET',`/constats/${r.json().constat.id}`,who.token);
      assert.equal(get.body,r.body); assert.equal(get.headers.etag,r.headers.etag);
      assert.equal(get.headers['content-encoding'],undefined);
      return r.json().constat;
    };
    let draft, foreignTag;
    await check('CRUD, two users, owner isolation and immutable revision zero', async () => {
      draft = await create(a, { notes: `run:${runId}`, official_form: {
        party_a: { driver_first_name: 'Synthetic A', circumstance_ids: ['PARKED'] }, party_b: { plate_number: 'TEST-B' },
        witnesses: [{name:'Synthetic initial witness',passenger_of:'none'}], complementary: {declarationPlace:'Synthetic initial place'} } });
      const bDraft = await create(b, { notes: `run:${runId}` });
      foreignTag = constatETag(bDraft);
      const initialRevision = await business.query('SELECT content,content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2', [a.uid, draft.id]);
      assert.deepEqual(draft.official_form.party_a.circumstance_ids,['PARKED']);
      assert.equal(draft.official_form.witnesses.length,1);
      assert.equal(draft.official_form.complementary.declarationPlace,'Synthetic initial place');
      assert.equal((await request('GET', `/constats/${draft.id}`, a.token)).statusCode, 200);
      for (const method of ['GET', 'PATCH']) assert.equal((await request(method, `/constats/${draft.id}`, b.token,
        method === 'PATCH' ? { notes: 'forbidden' } : undefined)).statusCode, 404);
      assert.equal((await request('GET', `/constats/${randomUUID()}`, b.token)).statusCode, 404);
      const list = (await request('GET', '/constats', b.token)).json().constats;
      assert.ok(list.some(d => d.id === bDraft.id)); assert.ok(list.every(d => d.id !== draft.id));
      const update = await request('PATCH', `/constats/${draft.id}`, a.token,
        { notes: null, latitude: 1, longitude: 2, official_form: { party_b: { observations: 'synthetic change' } } });
      assert.equal(update.statusCode, 200); assert.equal(update.json().constat.version, 2);
      assert.equal(update.json().constat.notes, null);
      assert.equal(update.json().constat.official_form.party_a.driver_first_name, 'Synthetic A');
      assert.deepEqual((await business.query('SELECT content,content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2', [a.uid, draft.id])).rows, initialRevision.rows);
      const parties = await business.query('SELECT side,user_uid FROM axiora.constat_parties WHERE owner_uid=$1 AND constat_id=$2 ORDER BY side', [a.uid, draft.id]);
      assert.deepEqual(parties.rows, [{ side: 'A', user_uid: a.uid }, { side: 'B', user_uid: null }]);
    });
    await check('strict validation and sessions', async () => {
      for (const payload of [{ owner_uid: b.uid }, { role: 'admin' }, { status: 'submitted' }, { approval_status: 'accepted' },
        { current_revision: 1 }, { version: 1 }, { reference_number: 'FAKE' }, { latitude: 1 }, { unknown: true },
        { official_form: { party_b: { user_uid: b.uid } } }, { official_form: { party_a: { signature: [{ x: 2, y: 0 }] } } }]) {
        assert.equal((await request('POST', '/constats', a.token, payload)).statusCode, 400);
        const patchPayload = Object.hasOwn(payload,'latitude') ? {latitude:null} : payload;
        assert.equal((await request('PATCH', `/constats/${draft.id}`, a.token, patchPayload)).statusCode, 400);
      }
      const malformed = await app.inject({ method: 'POST', url: '/constats', headers: {
        authorization: `Bearer ${a.token}`, 'content-type': 'application/json' }, payload: '{' });
      assert.equal(malformed.statusCode, 400);
      assert.equal((await request('POST', '/constats', a.token, { notes: 'x'.repeat(140000) })).statusCode, 413);
      for (const [method, url, payload] of [['POST','/constats',{}], ['GET','/constats'],
        ['GET',`/constats/${draft.id}`], ['PATCH',`/constats/${draft.id}`,{ notes: 'x' }]]) {
        assert.equal((await request(method, url, null, payload)).statusCode, 401);
        assert.equal((await request(method, url, 'x'.repeat(43), payload)).statusCode, 401);
      }
    });

    // Direct SQL probes always rollback, including expected deferred COMMIT errors.
    const rejectSQL = async (operation, code) => {
      const c = await business.connect();
      try {
        await c.query('BEGIN');
        await assert.rejects(async () => { await operation(c); await c.query('COMMIT'); }, e => e.code === code);
      } finally { await c.query('ROLLBACK'); c.release(); }
    };
    await check('ETag preconditions and complete nonmutation on 428/412/400', async () => {
      const snapshot = async () => {
        const all = [];
        for (const table of ['constats','constat_parties','official_forms','official_form_parties','constat_revisions','constat_party_circumstances','constat_witnesses']) {
          const idColumn = table==='constats'?'id':'constat_id';
          const r = await operator.query(`SELECT row_to_json(t)::text value FROM axiora.${table} t WHERE owner_uid=$1 AND ${idColumn}=$2`,[a.uid,draft.id]);
          all.push(r.rows.map(row=>row.value).sort());
        }
        return all;
      };
      const url = `/constats/${draft.id}`;
      const before = await snapshot();
      const current = await request('GET',url,a.token);
      const oldTag = current.headers.etag;
      for (const [tag,status] of [[null,428],['"stale"',412],[foreignTag,412],['W/'+oldTag,412],
        ['*',400],[oldTag+', '+oldTag,400],['bad',400],['',400],['"'+'x'.repeat(513)+'"',400]]) {
        const r = await request('PATCH',url,a.token,{notes:'must not persist',official_form:{party_b:{observations:'no'}}},tag);
        assert.equal(r.statusCode,status);assert.equal(r.headers.etag,undefined);
        assert.deepEqual(await snapshot(),before);
      }
      const changed = await request('PATCH',url,a.token,{official_form:{party_b:{observations:'nested ETag change'}}},oldTag);
      assert.equal(changed.statusCode,200); assert.notEqual(changed.headers.etag,oldTag);
      assert.equal(changed.headers.etag,'"'+createHash('sha256').update(changed.body,'utf8').digest('hex')+'"');
      const after = await snapshot();
      assert.equal((await request('PATCH',url,a.token,{notes:'stale'},oldTag)).statusCode,412);
      assert.deepEqual(await snapshot(),after);
      for (const id of [draft.id,randomUUID()]) for (const tag of [null,'*',oldTag]) {
        const r = await request('PATCH',`/constats/${id}`,b.token,{notes:'forbidden'},tag);
        assert.equal(r.statusCode,404);assert.equal(r.headers.etag,undefined);
      }
    });

    await check('extended form: circumstances A/B, witnesses, complementary merge, GPS, ETag and rollback', async () => {
      const url = `/constats/${draft.id}`;
      const original = await service.get(a.uid,draft.id);
      const revision = (await business.query('SELECT content,content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2',[a.uid,draft.id])).rows;
      const filled = await request('PATCH',url,a.token,{latitude:-90,longitude:180,official_form:{
        party_a:{circumstance_ids:['TURNING_LEFT','PARKED'],insurance_valid_from:'2026-01-01',insurance_valid_to:'2026-12-31'},
        party_b:{circumstance_ids:['REVERSING'],brand:'Synthetic',plate_number:'TEST',insurance_number:'TEST'},
        witnesses:[{name:'Synthetic witness',phone_number:'00000000',passenger_of:'B'},{}],
        complementary:{detailedAccidentCircumstances:'Synthetic',policeIntervened:true,authorityStation:'TEST',reportNumber:'TEST',
          driverDateOfBirth:'2000-01-01',isHabitualDriver:null,habitualDriverDetails:{description:'keep'},insuredSignature:[{x:0,y:1}]}
      }},constatETag(original));
      assert.equal(filled.statusCode,200); assert.notEqual(filled.headers.etag,constatETag(original));
      let form=filled.json().constat.official_form;
      assert.deepEqual(form.party_a.circumstance_ids,['PARKED','TURNING_LEFT']);assert.deepEqual(form.party_b.circumstance_ids,['REVERSING']);
      assert.equal(form.witnesses.length,2);assert.equal(form.witnesses[1].passenger_of,'none');
      const partial=await request('PATCH',url,a.token,{official_form:{complementary:{authorityStation:null,isHabitualDriver:false,driverDateOfBirth:null}}},filled.headers.etag);
      assert.equal(partial.statusCode,200); form=partial.json().constat.official_form;
      assert.equal(form.complementary.reportNumber,'TEST');assert.equal(form.complementary.authorityStation,null);
      assert.equal(form.complementary.driverDateOfBirth,null);assert.equal(form.complementary.isHabitualDriver,false);
      assert.deepEqual(form.party_a.circumstance_ids,['PARKED','TURNING_LEFT']);assert.equal(form.witnesses.length,2);
      const before=await service.get(a.uid,draft.id);
      for(const bad of [{party_a:{circumstance_ids:['UNKNOWN']}},{party_b:{circumstance_ids:['PARKED','PARKED']}},
        {witnesses:[{passenger_of:'C'}]},{witnesses:[{owner_uid:b.uid}]},{complementary:{status:'submitted'}},
        {complementary:{driverDateOfBirth:'2026-02-30'}},{party_a:{owner_details:{uid:b.uid}}}]) {
        assert.equal((await request('PATCH',url,a.token,{official_form:bad},partial.headers.etag)).statusCode,400);
        assert.deepEqual(await service.get(a.uid,draft.id),before);
      }
      assert.equal((await request('PATCH',url,a.token,{latitude:91,longitude:0},partial.headers.etag)).statusCode,400);
      assert.equal((await request('PATCH',url,a.token,{latitude:null},partial.headers.etag)).statusCode,400);
      // Inject real failures after collection DELETE/partial INSERT; all previous rows must return.
      for(const fragment of ['INSERT INTO axiora.constat_party_circumstances','INSERT INTO axiora.constat_witnesses']) {
        const failing=createConstatService({async connect(){const c=await business.connect();return{release:e=>c.release(e),async query(sql,values){
          if(sql.includes(fragment))await c.query('SELECT 1/0');return c.query(sql,values);
        }};}});
        await assert.rejects(failing.patch(a.uid,draft.id,{official_form:{party_a:{circumstance_ids:['OVERTAKING']},
          witnesses:[{name:'rollback'}],complementary:{reportNumber:'rollback'}}},constatETag(before)),e=>e.statusCode===500);
        assert.deepEqual(await service.get(a.uid,draft.id),before);
      }
      const clear=await request('PATCH',url,a.token,{latitude:null,longitude:null,official_form:{party_a:{circumstance_ids:[]},
        witnesses:[],complementary:{habitualDriverDetails:{description:null}}}},partial.headers.etag);
      assert.equal(clear.statusCode,200);assert.deepEqual(clear.json().constat.official_form.witnesses,[]);
      assert.deepEqual(clear.json().constat.official_form.party_a.circumstance_ids,[]);
      assert.deepEqual(clear.json().constat.official_form.party_b.circumstance_ids,['REVERSING']);
      const get=await request('GET',url,a.token);assert.equal(get.body,clear.body);assert.equal(get.headers.etag,clear.headers.etag);
      assert.equal((await request('PATCH',url,a.token,{notes:'stale'},partial.headers.etag)).statusCode,412);
      assert.equal((await request('PATCH',url,a.token,{notes:'missing'},null)).statusCode,428);
      assert.equal((await request('PATCH',url,b.token,{official_form:{witnesses:[]}},clear.headers.etag)).statusCode,404);
      assert.deepEqual((await business.query('SELECT content,content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2',[a.uid,draft.id])).rows,revision);
    });

    await check('owner read-only and injured records: preservation, explicit replacement, preconditions and rollback', async () => {
      const url=`/constats/${draft.id}`;
      const owner={legacyOwner:{retained:true}};
      const people=[{description:'Synthetic legacy record',legacyMedical:{retained:true}}];
      // Seed legacy-shaped data ONLY on this run's newly-created draft, never historical fixtures.
      const revision=(await business.query('SELECT content,content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2',[a.uid,draft.id])).rows;
      assert.equal(revision[0].content.notes,`run:${runId}`);
      const c=await operator.connect();
      try {
        await c.query('BEGIN');
        await c.query('UPDATE axiora.constats SET version=version+1 WHERE owner_uid=$1 AND id=$2',[a.uid,draft.id]);
        await c.query("UPDATE axiora.official_form_parties SET owner_details=$3 WHERE owner_uid=$1 AND constat_id=$2 AND side='A'",[a.uid,draft.id,JSON.stringify(owner)]);
        await c.query("UPDATE axiora.official_forms SET complementary=complementary || $3::jsonb WHERE owner_uid=$1 AND constat_id=$2",[a.uid,draft.id,JSON.stringify({injuredPeople:people,legacyComplement:{retained:true}})]);
        await c.query('COMMIT');
      } catch(e){await c.query('ROLLBACK');throw e;} finally {c.release();}
      let current=await request('GET',url,a.token);
      assert.deepEqual(current.json().constat.official_form.party_a.owner_details,owner);
      for(const input of [{has_injuries:false},{complementary:{}},{party_a:{}},{complementary:{reportNumber:null}}]){
        current=await request('PATCH',url,a.token,{official_form:input},current.headers.etag);
        assert.equal(current.statusCode,200);
        const form=current.json().constat.official_form;
        assert.deepEqual(form.party_a.owner_details,owner);assert.deepEqual(form.complementary.injuredPeople,people);
        assert.deepEqual(form.complementary.legacyComplement,{retained:true});
      }
      const legacy=await service.get(a.uid,draft.id);
      const denied=await request('PATCH',url,a.token,{official_form:{complementary:{injuredPeople:[{description:'replacement'}]}}},current.headers.etag);
      assert.equal(denied.statusCode,409);assert.equal(denied.headers.etag,undefined);assert.deepEqual(await service.get(a.uid,draft.id),legacy);
      current=await request('PATCH',url,a.token,{official_form:{complementary:{injuredPeople:[]}}},current.headers.etag);
      assert.equal(current.statusCode,200);assert.deepEqual(current.json().constat.official_form.complementary.injuredPeople,[]);
      const priorTag=current.headers.etag;
      const entries=[{firstName:'Synthetic',lastName:'Example',description:'Synthetic',address:'Synthetic',injuryDetails:'Synthetic',careFacility:'Synthetic'},{}];
      current=await request('PATCH',url,a.token,{official_form:{has_injuries:true,complementary:{injuredPeople:entries}}},priorTag);
      assert.equal(current.statusCode,200);assert.notEqual(current.headers.etag,priorTag);
      assert.deepEqual(current.json().constat.official_form.complementary.injuredPeople,entries);
      const before=await service.get(a.uid,draft.id);
      for(const [token,tag,status] of [[a.token,null,428],[a.token,priorTag,412],[b.token,current.headers.etag,404]]){
        const r=await request('PATCH',url,token,{official_form:{complementary:{injuredPeople:[]}}},tag);
        assert.equal(r.statusCode,status);assert.equal(r.headers.etag,undefined);assert.deepEqual(await service.get(a.uid,draft.id),before);
      }
      for(const form of [{complementary:{injuredPeople:null}},{complementary:{injuredPeople:[{verified:true}]}},
        {complementary:{injuredPeople:[{firstName:1}]}},{party_a:{owner_details:{}}}]){
        assert.equal((await request('PATCH',url,a.token,{official_form:form},current.headers.etag)).statusCode,400);
        assert.deepEqual(await service.get(a.uid,draft.id),before);
      }
      const failing=createConstatService({async connect(){const c=await business.connect();return{release:e=>c.release(e),async query(sql,values){
        if(sql.includes('UPDATE axiora.official_form_parties'))await c.query('SELECT 1/0');return c.query(sql,values);
      }};}});
      await assert.rejects(failing.patch(a.uid,draft.id,{official_form:{complementary:{injuredPeople:[{description:'rollback'}]},party_a:{observations:'rollback'}}},current.headers.etag),e=>e.statusCode===500);
      assert.deepEqual(await service.get(a.uid,draft.id),before);
      current=await request('PATCH',url,a.token,{official_form:{complementary:{injuredPeople:[{firstName:null}]}}},current.headers.etag);
      assert.equal(current.statusCode,200);assert.deepEqual(current.json().constat.official_form.complementary.injuredPeople,[{firstName:null}]);
      const get=await request('GET',url,a.token);assert.equal(get.body,current.body);assert.equal(get.headers.etag,current.headers.etag);
      assert.deepEqual(get.json().constat.official_form.party_a.owner_details,owner);
      assert.deepEqual((await business.query('SELECT content,content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2',[a.uid,draft.id])).rows,revision);
      await rejectSQL(c=>c.query("UPDATE axiora.official_form_parties SET owner_details='[]' WHERE owner_uid=$1 AND constat_id=$2 AND side='A'",[a.uid,draft.id]),'23514');
      await rejectSQL(c=>c.query("UPDATE axiora.official_forms SET complementary='[]' WHERE owner_uid=$1 AND constat_id=$2",[a.uid,draft.id]),'23514');
    });

    await check('PostgreSQL ACLs, checks, identity/version/history triggers and deferred FK/A', async () => {
      const args = [a.uid, draft.id];
      for (const sql of [
        'UPDATE axiora.constats SET notes=\'invalid version\' WHERE owner_uid=$1 AND id=$2',
        'UPDATE axiora.constats SET id=\'changed\',version=version+1 WHERE owner_uid=$1 AND id=$2',
        'UPDATE axiora.constats SET latitude=91,version=version+1 WHERE owner_uid=$1 AND id=$2',
        "UPDATE axiora.constats SET approval_status='accepted',version=version+1 WHERE owner_uid=$1 AND id=$2",
        "UPDATE axiora.official_form_parties SET initial_impact_x=2 WHERE owner_uid=$1 AND constat_id=$2 AND side='A'",
        "UPDATE axiora.official_forms SET sketch='{}' WHERE owner_uid=$1 AND constat_id=$2"
      ]) await rejectSQL(c => c.query(sql, args), '23514');
      await rejectSQL(c => c.query(`INSERT INTO axiora.constat_party_circumstances(owner_uid,constat_id,side,circumstance_code)
        VALUES($1,$2,'A','UNKNOWN')`,args),'23503');
      await rejectSQL(c => c.query(`INSERT INTO axiora.constat_witnesses(owner_uid,constat_id,position,passenger_of)
        VALUES($1,$2,0,'C')`,args),'23514');
      await rejectSQL(c => c.query('UPDATE axiora.users SET role=\'admin\' WHERE uid=$1', [a.uid]), '42501');
      await rejectSQL(c => c.query('UPDATE axiora.constat_revisions SET content=\'{}\' WHERE owner_uid=$1 AND constat_id=$2', args), '42501');
      // Isolated operator reaches the immutable trigger without changing runtime ACLs.
      const owner = await operator.connect();
      try {
        await owner.query('BEGIN');
        await assert.rejects(owner.query('UPDATE axiora.constat_revisions SET content=\'{}\' WHERE owner_uid=$1 AND constat_id=$2', args), e => e.code === '23514');
      } finally { await owner.query('ROLLBACK'); owner.release(); }
      await rejectSQL(async c => {
        await c.query('INSERT INTO axiora.constats(owner_uid,id) VALUES($1,$2)', [a.uid, randomUUID()]);
        await c.query('SET CONSTRAINTS axiora.constat_current_revision_fk IMMEDIATE');
      }, '23503');
      await rejectSQL(async c => {
        const id = randomUUID();
        await c.query('INSERT INTO axiora.constats(owner_uid,id) VALUES($1,$2)', [a.uid,id]);
        await c.query(`INSERT INTO axiora.constat_revisions(owner_uid,constat_id,revision,content,schema_version,content_sha256,created_by)
          VALUES($1,$2,0,'{}',1,$3,$1)`, [a.uid,id,emptyHash]);
      }, '23514');
      await rejectSQL(c => c.query("UPDATE axiora.constat_parties SET user_uid=$3 WHERE owner_uid=$1 AND constat_id=$2 AND side='A'", [a.uid,draft.id,b.uid]), '23514');
    });

    await check('atomic If-Match concurrent PATCH: exactly one 200 and one 412', async () => {
      const before = await service.get(a.uid, draft.id);
      const tag = constatETag(before);
      const results = await Promise.all([
        request('PATCH', `/constats/${draft.id}`, a.token, { notes: 'parallel A' }, tag),
        request('PATCH', `/constats/${draft.id}`, a.token, { notes: 'parallel B' }, tag)]);
      assert.deepEqual(results.map(r=>r.statusCode).sort(),[200,412]);
      const success = results.find(r=>r.statusCode===200);
      const failure = results.find(r=>r.statusCode===412);
      assert.equal(failure.headers.etag,undefined);
      const after = await service.get(a.uid, draft.id);
      assert.equal(after.version,before.version+1);
      assert.equal(after.notes,success.json().constat.notes);
      assert.equal(success.headers.etag,constatETag(after));
      const get = await request('GET',`/constats/${draft.id}`,a.token);
      assert.equal(get.body,success.body);assert.equal(get.headers.etag,success.headers.etag);
      // SQL compare-and-swap is a probe, not an API feature. API rejects client version.
      const sql = 'UPDATE axiora.constats SET version=version+1 WHERE owner_uid=$1 AND id=$2 AND version=$3';
      const counts = await Promise.all([business.query(sql,[a.uid,draft.id,after.version]), business.query(sql,[a.uid,draft.id,after.version])]);
      assert.deepEqual(counts.map(r => r.rowCount).sort(), [0,1]);
      const lock = await business.connect();
      try {
        await lock.query('BEGIN'); await lock.query('SELECT 1 FROM axiora.constats WHERE owner_uid=$1 AND id=$2 FOR UPDATE',[a.uid,draft.id]);
        await rejectSQL(async c => {
          await c.query("SET LOCAL lock_timeout='150ms'");
          await c.query('UPDATE axiora.official_forms SET has_injuries=true WHERE owner_uid=$1 AND constat_id=$2',[a.uid,draft.id]);
        }, '55P03');
      } finally { await lock.query('ROLLBACK'); lock.release(); }
    });

    await check('noneditable submitted/final SQL fixtures, final parent/child guards', async () => {
      // Fixtures exercise existing database semantics; no submission/B API is implemented.
      for (const state of ['pending', 'accepted', 'rejected']) {
        const d = await create(a, { notes: `run:${runId}:${state}` });
        const c = await business.connect();
        try {
          await c.query('BEGIN');
          await c.query(`INSERT INTO axiora.constat_revisions(owner_uid,constat_id,revision,content,schema_version,content_sha256,created_by)
            VALUES($1,$2,1,'{}',1,$3,$1)`, [a.uid,d.id,emptyHash]);
          await c.query(`UPDATE axiora.constat_parties SET confirmed_at=clock_timestamp(),confirmed_by=$1,confirmed_revision=1
            WHERE owner_uid=$1 AND constat_id=$2 AND side='A'`,[a.uid,d.id]);
          await c.query("UPDATE axiora.constat_parties SET user_uid=$3 WHERE owner_uid=$1 AND constat_id=$2 AND side='B'",[a.uid,d.id,b.uid]);
          await c.query(`UPDATE axiora.constats SET status='submitted',approval_status='pending',submitted_at=clock_timestamp(),
            client_request_id=$3,current_revision=1,version=version+1 WHERE owner_uid=$1 AND id=$2`,[a.uid,d.id,randomUUID()]);
          if (state !== 'pending') {
            await c.query(state === 'accepted'
              ? `UPDATE axiora.constat_parties SET confirmed_at=clock_timestamp(),confirmed_by=$3,confirmed_revision=1 WHERE owner_uid=$1 AND constat_id=$2 AND side='B'`
              : `UPDATE axiora.constat_parties SET rejected_at=clock_timestamp(),rejected_by=$3,rejection_reason='Synthetic SQL fixture' WHERE owner_uid=$1 AND constat_id=$2 AND side='B'`,[a.uid,d.id,b.uid]);
            await c.query(`UPDATE axiora.constats SET approval_status=$3,approval_response=$3,
              approval_responded_at=clock_timestamp(),version=version+1 WHERE owner_uid=$1 AND id=$2`,[a.uid,d.id,state]);
          }
          await c.query('COMMIT');
        } catch (e) { await c.query('ROLLBACK'); throw e; } finally { c.release(); }
        assert.equal((await request('PATCH',`/constats/${d.id}`,a.token,{ notes: 'forbidden' })).statusCode,409);
        assert.equal((await request('PATCH',`/constats/${d.id}`,b.token,{ notes: 'forbidden' })).statusCode,404);
        if (state !== 'pending') {
          await rejectSQL(c => c.query('UPDATE axiora.constats SET version=version+1 WHERE owner_uid=$1 AND id=$2',[a.uid,d.id]),'23514');
          await rejectSQL(c => c.query('UPDATE axiora.official_forms SET has_injuries=true WHERE owner_uid=$1 AND constat_id=$2',[a.uid,d.id]),'23514');
          await rejectSQL(c => c.query(`INSERT INTO axiora.constat_party_circumstances(owner_uid,constat_id,side,circumstance_code)
            VALUES($1,$2,'A','PARKED')`,[a.uid,d.id]),'23514');
          await rejectSQL(c => c.query(`INSERT INTO axiora.constat_witnesses(owner_uid,constat_id,position)
            VALUES($1,$2,0)`,[a.uid,d.id]),'23514');
        }
      }
    });

    await check('real PostgreSQL error after partial writes rolls back whole aggregate', async () => {
      const counts = async () => (await business.query(`SELECT
        (SELECT count(*)::int FROM axiora.constats) AS parents,
        (SELECT count(*)::int FROM axiora.constat_parties) AS parties,
        (SELECT count(*)::int FROM axiora.official_forms) AS forms,
        (SELECT count(*)::int FROM axiora.official_form_parties) AS form_parties,
        (SELECT count(*)::int FROM axiora.constat_revisions) AS revisions`)).rows;
      // Fault injection forwards all SQL to PostgreSQL; SELECT 1/0 aborts the real transaction.
      const failing = fragment => createConstatService({ async connect() {
        const c = await business.connect(); return { release: e => c.release(e), async query(sql, values) {
          if (sql.includes(fragment)) await c.query('SELECT 1/0');
          return c.query(sql,values);
        } };
      } });
      for (const fragment of ['INSERT INTO axiora.constat_parties', 'INSERT INTO axiora.official_forms',
        'INSERT INTO axiora.official_form_parties', 'INSERT INTO axiora.constat_revisions', 'COMMIT']) {
        const before = await counts();
        await assert.rejects(failing(fragment).create(a.uid, {}), e => e.statusCode === 500);
        assert.deepEqual(await counts(), before);
      }
      const before = await service.get(a.uid,draft.id);
      await assert.rejects(failing('UPDATE axiora.official_form_parties').patch(a.uid,draft.id,
        { notes: 'must rollback', official_form: { has_injuries: true, party_a: { observations: 'rollback' } } }, constatETag(before)), e => e.statusCode === 500);
      assert.deepEqual(await service.get(a.uid,draft.id), before);
    });
    await check('H1 profile GETs through actual auth/runtime roles: ETag, isolation and selection nonmutation', async () => {
      const before = (await operator.query('SELECT row_to_json(u)::text value FROM axiora.user_primary_profiles u ORDER BY owner_uid')).rows;
      for (const who of [a,b]) {
        const r = await request('GET','/profiles/primary',who.token);
        assert.equal(r.statusCode,200);assert.equal(r.headers['cache-control'],'no-store');
        assert.equal(r.headers.etag,'"'+createHash('sha256').update(r.body).digest('hex')+'"');
        assert.equal((await request('GET',`/profiles/driver/${randomUUID()}`,who.token)).statusCode,404);
      }
      for (const url of ['/profiles/primary','/profiles/driver/missing'])
        assert.equal((await request('GET',url,null)).statusCode,401);
      assert.deepEqual((await operator.query('SELECT row_to_json(u)::text value FROM axiora.user_primary_profiles u ORDER BY owner_uid')).rows,before);
    });
    await check('H2 conditional creation and real concurrent PATCH: exactly one winner, no Constat or selection changes', async () => {
      const id=`driver_${randomUUID()}`;const url=`/profiles/driver/${id}`;
      const snapshot=async()=>{
        const hash=createHash('sha256');
        for(const table of ['user_primary_profiles','constats','constat_parties','constat_revisions','official_forms',
          'official_form_parties','constat_party_circumstances','constat_witnesses','constat_scan_links']){
          hash.update(table);hash.update(JSON.stringify((await operator.query(`SELECT row_to_json(t)::text value FROM axiora.${table} t`)).rows.map(r=>r.value).sort()));
        }
        return hash.digest('hex');
      };
      const before=await snapshot();
      const put=()=>app.inject({method:'PUT',url,headers:{authorization:`Bearer ${a.token}`,'if-none-match':'*'},payload:{fullName:'TEST ORIGINAL'}});
      const creations=await Promise.all([put(),put()]);assert.deepEqual(creations.map(r=>r.statusCode).sort(),[201,412]);
      const created=creations.find(r=>r.statusCode===201);assert.equal(created.json().profile.isPrimary,false);
      const tag=created.headers.etag;
      const patches=await Promise.all(['TEST CHANGE A','TEST CHANGE B'].map(fullName=>request('PATCH',url,a.token,{fullName},tag)));
      assert.deepEqual(patches.map(r=>r.statusCode).sort(),[200,412]);
      const winner=patches.find(r=>r.statusCode===200);const read=await request('GET',url,a.token);
      assert.equal(read.body,winner.body);assert.equal(read.headers.etag,winner.headers.etag);assert.notEqual(read.headers.etag,tag);
      assert.equal((await request('PATCH',url,b.token,{fullName:'FORBIDDEN'},tag)).statusCode,404);
      assert.equal((await put()).statusCode,412);assert.equal((await request('GET',url,a.token)).body,read.body);
      assert.equal(await snapshot(),before);
      assert.equal((await operator.query('SELECT count(*)::int total FROM axiora.driver_profiles')).rows[0].total,baselineCounts.drivers+1);
    });
    if (primaryConcurrencyAvailable) await check('H2-B real concurrent selection PATCH: absent row and existing row each have exactly one winner', async () => {
      // Never overwrite a retained selection fixture on a subsequent run. A fresh
      // absent row is necessary for this real COMMIT test with two existing users.
      assert.equal((await operator.query('SELECT owner_uid FROM axiora.user_primary_profiles WHERE owner_uid=$1',[b.uid])).rowCount,0,
        'Selection concurrency fixture already exists: stop without changing it');
      const frozen=async()=>{
        const hash=createHash('sha256');
        for(const table of ['driver_profiles','vehicle_profiles','insurance_profiles','constats','constat_parties','constat_revisions',
          'official_forms','official_form_parties','constat_party_circumstances','constat_witnesses','constat_scan_links']){
          hash.update(table);hash.update(JSON.stringify((await operator.query(`SELECT row_to_json(t)::text value FROM axiora.${table} t`)).rows.map(r=>r.value).sort()));
        }
        return hash.digest('hex');
      };
      const before=await frozen();
      for(const absent of [true,false]){
        const get=await request('GET','/profiles/primary',b.token);assert.equal(get.statusCode,200);
        assert.equal(get.json().selectionUpdatedAt===null,absent);
        const results=await Promise.all([request('PATCH','/profiles/primary',b.token,{driver:null},get.headers.etag),
          request('PATCH','/profiles/primary',b.token,{insurance:null},get.headers.etag)]);
        assert.deepEqual(results.map(r=>r.statusCode).sort(),[200,412]);
        const winner=results.find(r=>r.statusCode===200),read=await request('GET','/profiles/primary',b.token);
        assert.equal(winner.body,read.body);assert.equal(winner.headers.etag,read.headers.etag);assert.notEqual(read.headers.etag,get.headers.etag);
        for(const kind of ['driver','vehicle','insurance'])assert.deepEqual(read.json().primary[kind],{id:null,profile:null});
      }
      assert.equal(await frozen(),before);
    });
    else process.stdout.write('NOT REPLAYED H2-B committed selection concurrency probe: retained singleton fixture preserved; not counted as PASS.\n');
    await check('expired/revoked sessions and exactly two ordinary users', async () => {
      await operator.query("UPDATE axiora.auth_sessions SET expires_at=created_at+interval '1 millisecond' WHERE refresh_hash=$1",
        [createHash('sha256').update(b.token).digest('hex')]);
      await new Promise(ok => setTimeout(ok,10));
      assert.equal((await request('GET','/constats',b.token)).statusCode,401);
      for (const url of ['/profiles/primary','/profiles/driver/missing'])
        assert.equal((await request('GET',url,b.token)).statusCode,401);
      assert.equal((await request('PATCH','/profiles/driver/missing',b.token,{fullName:'TEST'},'"tag"')).statusCode,401);
      assert.equal((await request('PATCH','/profiles/primary',b.token,{driver:null},'"tag"')).statusCode,401);
      assert.equal((await app.inject({method:'PUT',url:'/profiles/driver/missing',headers:{authorization:`Bearer ${b.token}`,'if-none-match':'*'},payload:{fullName:'TEST'}})).statusCode,401);
      assert.equal((await request('PATCH',`/constats/${draft.id}`,b.token,{notes:'expired'},null)).statusCode,401);
      assert.equal((await request('POST','/auth/logout',a.token)).statusCode,204);
      assert.equal((await request('GET','/constats',a.token)).statusCode,401);
      for (const url of ['/profiles/primary','/profiles/driver/missing'])
        assert.equal((await request('GET',url,a.token)).statusCode,401);
      assert.equal((await request('PATCH','/profiles/driver/missing',a.token,{fullName:'TEST'},'"tag"')).statusCode,401);
      assert.equal((await request('PATCH','/profiles/primary',a.token,{driver:null},'"tag"')).statusCode,401);
      assert.equal((await app.inject({method:'PUT',url:'/profiles/driver/missing',headers:{authorization:`Bearer ${a.token}`,'if-none-match':'*'},payload:{fullName:'TEST'}})).statusCode,401);
      assert.equal((await request('PATCH',`/constats/${draft.id}`,a.token,{notes:'revoked'},null)).statusCode,401);
      const users = await operator.query('SELECT uid,role FROM axiora.users ORDER BY uid');
      assert.equal(users.rowCount,2); assert.ok(users.rows.every(r => r.role === 'user' && [a.uid,b.uid].includes(r.uid)));
      const consistency = await business.query(`SELECT count(*)::int AS broken FROM axiora.constats c WHERE
        NOT EXISTS (SELECT 1 FROM axiora.constat_parties p WHERE p.owner_uid=c.owner_uid AND p.constat_id=c.id AND p.side='A' AND p.user_uid=c.owner_uid)
        OR NOT EXISTS (SELECT 1 FROM axiora.constat_revisions r WHERE r.owner_uid=c.owner_uid AND r.constat_id=c.id AND r.revision=c.current_revision)
        OR NOT EXISTS (SELECT 1 FROM axiora.official_forms f WHERE f.owner_uid=c.owner_uid AND f.constat_id=c.id)`);
      assert.equal(consistency.rows[0].broken,0);
    });
    await check('historical rows preserved and exact run fixture deltas', async () => {
      for (const [quoted, before] of historical) {
        const after = new Set((await operator.query(`SELECT row_to_json(t)::text AS value FROM axiora.${quoted} t`)).rows.map(r => r.value));
        assert.ok(before.every(row => after.has(row)), 'Historical row modified or removed');
      }
      const counts = (await operator.query(`SELECT (SELECT count(*)::int FROM axiora.users) users,
        (SELECT count(*)::int FROM axiora.auth_sessions) sessions,
        (SELECT count(*)::int FROM axiora.constats) constats`)).rows[0];
      assert.deepEqual(counts, {users:2,sessions:baselineCounts.sessions+2,constats:baselineCounts.constats+5});
    });
    await writeFile(resolve(sandbox,`validation-${runId}.json`),JSON.stringify({runId,passed,failed:0,
      target,systemIdentifier:manifest.systemIdentifier,historicalRowsPreserved:true,
      sourceConnections:0,retained:true},null,2),{flag:'wx'});
    process.stdout.write(`RESULT ${passed} PASS / 0 FAIL; run ${runId}; fixtures retained.\n`);
  } finally {
    if (app) await app.close();
    await Promise.all(raw.map(p => p.end()));
  }
}
main().catch(error => {
  // Print locations and SQLSTATE only; assertion values/payloads can contain tokens.
  const code = typeof error.code === 'string' && /^[A-Z0-9_]+$/.test(error.code) ? error.code : 'internal';
  process.stderr.write(`FAIL isolated integration/preflight (${code}); no automatic cleanup.\n`);
  for (const line of String(error.stack ?? '').split('\n').slice(1)) {
    if (/^\s+at /.test(line)) process.stderr.write(line + '\n');
  }
  process.exitCode = 1;
});
