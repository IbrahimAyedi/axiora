// TASK 5C.3-H2-B. Existing cluster only; all targeted fixtures roll back.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { spawnSync } from 'node:child_process';
import { resolve } from 'node:path';
import { randomUUID, randomBytes, createHash } from 'node:crypto';
import { Pool } from 'pg';
import { sandbox, target, approval, loadManifest, guardedPool } from './safety.mjs';
import { createConstatService, constatETag, constatRepresentation } from '../../dist/constats.js';
import { createProfileService, profileKinds, profileETag } from '../../dist/profiles.js';
import { createAuthService } from '../../dist/auth.js';
import { buildAppWithAuth } from '../../dist/app.js';

let passed = 0, failed = 0;
const raw = [];
let operator, business;
try {
  const env = { ...process.env };
  for (const key of Object.keys(env)) if (/^PG/i.test(key) || key === 'DATABASE_URL' || key.startsWith('AXIORA_IT_')) delete env[key];
  const decrypted = spawnSync('powershell.exe', ['-NoProfile','-NonInteractive','-Command',
    '$s=ConvertTo-SecureString ([Console]::In.ReadToEnd().Trim()); [System.Net.NetworkCredential]::new("",$s).Password'],
    {input:await readFile(resolve(sandbox,'credentials.dpapi'),'utf8'),encoding:'utf8',windowsHide:true,env});
  assert.equal(decrypted.status,0);
  const credentials=JSON.parse(decrypted.stdout);
  const manifest=await loadManifest(process.argv.slice(2),{...env,AXIORA_IT_APPROVAL:approval,
    AXIORA_IT_OPERATOR_PASSWORD:credentials.operator,AXIORA_IT_APP_PASSWORD:credentials.app,AXIORA_IT_AUTH_PASSWORD:credentials.auth});
  const make=(role,password,admin=false)=>{
    const pool=new Pool({...target,user:role,password,max:2,ssl:false,connectionTimeoutMillis:3000,
      statement_timeout:5000,idle_in_transaction_session_timeout:15000,application_name:'axiora-profile-capture-it'});
    raw.push(pool);return guardedPool(pool,role,manifest,admin,admin?undefined:()=>operator.query('SELECT 1'));
  };
  operator=make('axiora_it_operator',credentials.operator,true);
  business=make('axiora_app',credentials.app);
  const users=(await operator.query('SELECT uid,email_normalized FROM axiora.users ORDER BY email_normalized')).rows;
  assert.deepEqual(users.map(u=>u.email_normalized),['synthetic-a@axiora.invalid','synthetic-b@axiora.invalid']);
  const [a,b]=users.map(u=>u.uid);
  const state=async()=>{
    const tables=(await operator.query("SELECT tablename FROM pg_tables WHERE schemaname='axiora' ORDER BY tablename")).rows;
    const hash=createHash('sha256');
    for(const {tablename} of tables){
      assert.match(tablename,/^[a-z_]+$/);
      const rows=(await operator.query(`SELECT row_to_json(t)::text AS value FROM axiora.${tablename} t`)).rows;
      hash.update(tablename);hash.update(JSON.stringify(rows.map(r=>r.value).sort()));
    }
    return hash.digest('hex');
  };
  const baseline=await state();
  const check=async(name,fn)=>{
    const c=await business.connect();
    try{
      await c.query('BEGIN');
      const poolFor=(failure='')=>({async connect(){return {release(){},async query(sql,values){
        if(sql.startsWith('BEGIN'))return c.query('SAVEPOINT service_tx');
        if(sql==='COMMIT'){
          await c.query('SET CONSTRAINTS ALL IMMEDIATE');await c.query('SET CONSTRAINTS ALL DEFERRED');
          return c.query('RELEASE SAVEPOINT service_tx');
        }
        if(sql==='ROLLBACK'){await c.query('ROLLBACK');return {rows:[],rowCount:0};}
        if(failure&&sql.includes(failure))return c.query('SELECT 1/0');
        return c.query(sql,values);
      }};}});
      await fn(c,failure=>createProfileService(poolFor(failure)),()=>createConstatService(poolFor()));
      passed++;console.log(`PASS ${name}`);
    }catch(error){
      failed++;console.error(`FAIL ${name}; private details suppressed`);
      // Locations and SQLSTATE only, never assertion operands or SQL messages.
      for(const line of String(error.stack??'').split('\n').slice(1,3))if(/^\s+at /.test(line))console.error(line);
    }finally{await c.query('ROLLBACK');c.release();}
  };
  const profilesFixture=async(c)=>{
    const id=randomUUID();
    for(const who of [a,b])for(const kind of profileKinds)
      await c.query(`INSERT INTO axiora.${kind}_profiles(owner_uid,id,verification_status) VALUES($1,$2,'unverified')`,[who,id]);
    return id;
  };
  const frozen=async(c,includeProfiles=false)=>{
    const hash=createHash('sha256');
    const tables=['constats','constat_parties','constat_revisions','official_forms','official_form_parties',
      'constat_party_circumstances','constat_witnesses','constat_scan_links'];
    if(includeProfiles)tables.push('driver_profiles','vehicle_profiles','insurance_profiles');
    for(const table of tables){hash.update(table);hash.update(JSON.stringify((await c.query(`SELECT row_to_json(t)::text value FROM axiora.${table} t`)).rows.map(r=>r.value).sort()));}
    return hash.digest('hex');
  };
  for(const kind of profileKinds)await check(`${kind} unverified owner selection, colliding IDs and exact isPrimary`,async(c,profiles)=>{
    const id=await profilesFixture(c);const s=profiles();const before=await frozen(c,true);
    const original=await s.primary(a);const individual=await s.get(a,kind,id);
    const updated=await s.patchPrimary(a,{[kind]:id},profileETag(original));
    assert.equal(updated.primary[kind].id,id);assert.equal(updated.primary[kind].profile.userId,a);
    assert.equal(updated.primary[kind].profile.isPrimary,true);assert.equal(updated.primary[kind].profile.verificationStatus,'unverified');
    const selected=await s.get(a,kind,id);assert.equal(selected.profile.isPrimary,true);assert.notEqual(profileETag(selected),profileETag(individual));
    assert.equal((await s.get(b,kind,id)).profile.isPrimary,false);assert.equal(await frozen(c,true),before);
  });
  await check('three selections, one-type replacement, explicit deselection and no fallback',async(c,profiles)=>{
    const first=await profilesFixture(c),next=await profilesFixture(c);const s=profiles();
    const before=await frozen(c,true);let current=await s.primary(a);
    current=await s.patchPrimary(a,{driver:first,vehicle:first,insurance:first},profileETag(current));
    current=await s.patchPrimary(a,{driver:next},profileETag(current));
    assert.equal(current.primary.vehicle.id,first);assert.equal(current.primary.insurance.id,first);
    assert.equal((await s.get(a,'driver',first)).profile.isPrimary,false);
    assert.equal((await s.get(a,'driver',next)).profile.isPrimary,true);
    const oldTag=profileETag(await s.get(a,'driver',next));
    current=await s.patchPrimary(a,{driver:null},profileETag(current));
    assert.deepEqual(current.primary.driver,{id:null,profile:null});assert.equal((await s.get(a,'driver',next)).profile.isPrimary,false);
    assert.notEqual(profileETag(await s.get(a,'driver',next)),oldTag);
    current=await s.patchPrimary(a,{vehicle:null,insurance:null},profileETag(current));
    for(const kind of profileKinds)assert.deepEqual(current.primary[kind],{id:null,profile:null});
    assert.equal(await frozen(c,true),before);
  });
  await check('absent row: GET is read only, explicit null creates a version, no-op renews ETag',async(c,profiles)=>{
    assert.equal((await c.query('SELECT owner_uid FROM axiora.user_primary_profiles WHERE owner_uid=$1',[a])).rowCount,0);
    const s=profiles();const absent=await s.primary(a);assert.equal(absent.selectionUpdatedAt,null);
    assert.equal((await c.query('SELECT owner_uid FROM axiora.user_primary_profiles WHERE owner_uid=$1',[a])).rowCount,0);
    const first=await s.patchPrimary(a,{driver:null},profileETag(absent));assert.ok(first.selectionUpdatedAt);
    assert.notEqual(profileETag(first),profileETag(absent));
    const second=await s.patchPrimary(a,{driver:null},profileETag(first));assert.notEqual(profileETag(first),profileETag(second));
    assert.deepEqual(first.primary,second.primary);
  });
  for(const [header,status] of [[undefined,428],['"stale"',412],['W/"tag"',412],['*',400],['bad',400]])
    await check(`selection precondition ${String(header)} yields ${status} with complete rollback`,async(c,profiles)=>{
      const before=await state();await assert.rejects(profiles().patchPrimary(a,{driver:null},header),e=>e.statusCode===status);assert.equal(await state(),before);
    });
  for(const foreign of [false,true])await check(`${foreign?'foreign':'missing'} profile rejected uniformly, no partial selection`,async(c,profiles)=>{
    const id=await profilesFixture(c);const ref=randomUUID();if(foreign)await c.query('INSERT INTO axiora.driver_profiles(owner_uid,id) VALUES($1,$2)',[b,ref]);
    const s=profiles();const current=await s.primary(a);const before=await state();
    await assert.rejects(s.patchPrimary(a,{vehicle:id,driver:ref},profileETag(current)),e=>e.statusCode===409&&e.message==='Primary profile unavailable');
    assert.equal(await state(),before);
  });
  await check('composite FK independently rejects foreign selection in PostgreSQL',async c=>{
    const id=randomUUID();await c.query('INSERT INTO axiora.driver_profiles(owner_uid,id) VALUES($1,$2)',[b,id]);
    await assert.rejects(c.query(`INSERT INTO axiora.user_primary_profiles(owner_uid,driver_profile_id) VALUES($1,$2)
      ON CONFLICT(owner_uid) DO UPDATE SET driver_profile_id=$2`,[a,id]),e=>e.code==='23503');await c.query('ROLLBACK');
  });
  await check('PostgreSQL failure after selection write rolls back selection and all targeted fixtures',async(c,profiles)=>{
    const id=await profilesFixture(c);const s=profiles();const current=await s.primary(a);let reads=0;
    const failing=createProfileService({async connect(){return {release(){},async query(sql,values){
      if(sql==='BEGIN')return c.query('SAVEPOINT failure_tx');if(sql==='ROLLBACK')return c.query('ROLLBACK');
      if(sql.includes('selection_updated_at')&&++reads===2)return c.query('SELECT 1/0');return c.query(sql,values);
    }};}});
    const before=await state();await assert.rejects(failing.patchPrimary(a,{driver:id},profileETag(current)),e=>e.statusCode===500);assert.equal(await state(),before);
  });
  await check('next Constat captures new selection; historical snapshots/form/revisions/flags/version/ETag frozen',async(c,profiles,constats)=>{
    const first=await profilesFixture(c),next=await profilesFixture(c);const s=profiles(),drafts=constats();
    let current=await s.primary(a);current=await s.patchPrimary(a,{driver:first,vehicle:first,insurance:first},profileETag(current));
    const old=await drafts.create(a,{official_form:{party_a:{driver_first_name:'TEST DECLARED'}}});const before=await frozen(c);const oldTag=constatETag(old);
    current=await s.patchPrimary(a,{driver:next,vehicle:null},profileETag(current));
    assert.equal(await frozen(c),before);assert.deepEqual(await drafts.get(a,old.id),old);assert.equal(constatETag(await drafts.get(a,old.id)),oldTag);
    const fresh=await drafts.create(a,{});assert.equal(fresh.party_a_profiles.driver_profile_id,next);
    assert.equal(fresh.party_a_profiles.vehicle_snapshot,null);assert.equal(fresh.party_a_profiles.insurance_profile_id,first);assert.equal(fresh.is_auto_filled,true);
    current=await s.patchPrimary(a,{driver:null,insurance:null},profileETag(current));
    const empty=await drafts.create(a,{});assert.equal(empty.is_auto_filled,false);
    assert.deepEqual(await drafts.get(a,old.id),old);assert.deepEqual(await drafts.get(a,fresh.id),fresh);
  });
  await check('selected profile PATCH invalidates primary ETag; stale selection refused',async(c,profiles)=>{
    const id=await profilesFixture(c);const s=profiles();let current=await s.primary(a);
    current=await s.patchPrimary(a,{driver:id},profileETag(current));const p=await s.get(a,'driver',id);
    await s.patch(a,'driver',id,{fullName:'TEST CHANGED'},profileETag(p));
    assert.notEqual(profileETag(await s.primary(a)),profileETag(current));
    await assert.rejects(s.patchPrimary(a,{driver:null},profileETag(current)),e=>e.statusCode===412);
  });
  await check('real owner lock blocks simultaneous profile PATCH while selection transaction is open',async(c,profiles)=>{
    const id=await profilesFixture(c);const s=profiles();const initial=await s.primary(a);
    await s.patchPrimary(a,{driver:id},profileETag(initial));
    const other=await business.connect();
    try{
      await other.query("SET lock_timeout='120ms'");
      const contender=createProfileService({async connect(){return {release(){},query:(sql,values)=>other.query(sql,values)};}});
      // The lock is acquired before reading the (uncommitted) profile. A 500 here
      // is the sanitized lock-timeout rollback, not a missing-profile response.
      await assert.rejects(contender.patch(a,'driver',id,{fullName:'FORBIDDEN'},'"tag"'),e=>e.statusCode===500);
    }finally{await other.query('ROLLBACK');await other.query("SET lock_timeout='0'");other.release();}
  });
  await check('HTTP real session resolution, owner-derived selection, closed DTO and ETag bytes',async(c,profiles)=>{
    const id=await profilesFixture(c);const op=await operator.connect();let app;
    try{
      await op.query('BEGIN');const tokens={};
      for(const state of ['valid','expired','revoked']){
        const token=randomBytes(32).toString('base64url');tokens[state]=token;
        await op.query(`INSERT INTO axiora.auth_sessions(id,user_uid,refresh_hash,family_id,expires_at,auth_version,created_at,revoked_at)
          SELECT $1,uid,$2,$1,clock_timestamp()+$3::interval,auth_version,clock_timestamp()-interval '2 hours',
          CASE WHEN $4 THEN clock_timestamp() ELSE NULL END FROM axiora.users WHERE uid=$5`,
          [randomUUID(),createHash('sha256').update(token).digest('hex'),state==='expired'?'-1 hour':'1 hour',state==='revoked',a]);
      }
      const auth=createAuthService({async connect(){return {release(){},query:(sql,values)=>op.query(sql,values)};}});
      let logs='';app=buildAppWithAuth({app:business,auth:operator},auth,{write(value){logs+=value;}},undefined,profiles());
      const headers={authorization:`Bearer ${tokens.valid}`};const get=await app.inject({url:'/profiles/primary',headers});
      const r=await app.inject({method:'PATCH',url:'/profiles/primary',headers:{...headers,'if-match':get.headers.etag},payload:{driver:id}});
      assert.equal(r.statusCode,200);assert.equal(r.headers.etag,'"'+createHash('sha256').update(r.body).digest('hex')+'"');
      assert.equal(r.headers['cache-control'],'no-store');assert.equal(r.json().primary.driver.profile.userId,a);
      for(const payload of [{owner_uid:b},{isPrimary:true},{driver:{id}},{selectionUpdatedAt:'forged'},{}])
        assert.equal((await app.inject({method:'PATCH',url:'/profiles/primary',headers,payload})).statusCode,400);
      for(const state of ['missing','expired','revoked'])assert.equal((await app.inject({method:'PATCH',url:'/profiles/primary',
        headers:state==='missing'?{}:{authorization:`Bearer ${tokens[state]}`},payload:{driver:null}})).statusCode,401);
      assert.ok(!logs.includes(id));for(const token of Object.values(tokens))assert.ok(!logs.includes(token));
    }finally{if(app)await app.close();await op.query('ROLLBACK');op.release();}
  });
  assert.equal(await state(),baseline,'Historical rows changed');passed++;console.log('PASS exact historical fingerprint unchanged; all selection fixtures rolled back');
}catch{failed++;console.error('FAIL isolated primary-selection preflight or preservation; private details suppressed');}
finally{await Promise.all(raw.map(pool=>pool.end()));}
console.log(`RESULT ${passed} PASS / ${failed} FAIL; rollback-only targeted fixtures; no cleanup.`);
if(failed)process.exitCode=1;
