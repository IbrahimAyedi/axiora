// TASK 5C.3-H2-A. Existing cluster only; all targeted fixtures roll back. No selection writes.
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
  const empty={driver:{fullName:''},vehicle:{plateNumber:''},insurance:{companyName:''}};
  const ownedScan=async(c,who)=>{const id=randomUUID();await c.query("INSERT INTO axiora.document_scans(owner_uid,id,scan_type) VALUES($1,$2,'other')",[who,id]);return id;};
  const invariant=async c=>{
    const hash=createHash('sha256');
    for(const table of ['user_primary_profiles','constats','constat_parties','official_forms','official_form_parties',
      'constat_revisions','constat_party_circumstances','constat_witnesses','constat_scan_links']){
      hash.update(table);hash.update(JSON.stringify((await c.query(`SELECT row_to_json(t)::text value FROM axiora.${table} t`)).rows.map(r=>r.value).sort()));
    }
    return hash.digest('hex');
  };
  for(const kind of profileKinds)await check(`${kind}: conditional create, server metadata, PATCH/read ETag and repeat protection`,async(c,profiles)=>{
    const s=profiles();const id=`${kind}_${randomUUID()}`;const before=await invariant(c);
    const created=await s.create(a,kind,id,empty[kind],'*');const p=created.profile;
    assert.equal(p.id,id);assert.equal(p.userId,a);assert.equal(p.isPrimary,false);assert.equal(p.verificationStatus,'unverified');
    assert.ok(p.createdAt);assert.ok(p.updatedAt);assert.deepEqual(await s.get(a,kind,id),created);
    // A duplicate conditional request rolls its transaction back; make it last in
    // this scenario, after proving the successful update and preserved history.
    const key=kind==='driver'?'fullName':kind==='vehicle'?'plateNumber':'companyName';
    const updated=await s.patch(a,kind,id,{[key]:'TEST-CHANGED'},profileETag(created));
    assert.equal(updated.profile[key],'TEST-CHANGED');assert.equal(updated.profile.createdAt,p.createdAt);
    assert.notEqual(updated.profile.updatedAt,p.updatedAt);assert.notDeepEqual(updated,created);
    assert.equal(await invariant(c),before);
    await assert.rejects(s.create(a,kind,id,{[key]:'FORBIDDEN-OVERWRITE'},'*'),e=>e.statusCode===412);
  });
  await check('foreign and missing PATCH uniform 404; colliding IDs remain owner-scoped',async(c,profiles)=>{
    const id=randomUUID();const s=profiles();
    for(const who of [a,b])await s.create(who,'driver',id,{fullName:who===a?'TEST-A':'TEST-B'},'*');
    const own=await s.get(a,'driver',id);const tag=profileETag(own);
    const changed=await s.patch(a,'driver',id,{fullName:'TEST-CHANGED-A'},tag);
    assert.equal(changed.profile.userId,a);assert.equal((await s.get(b,'driver',id)).profile.fullName,'TEST-B');
    await assert.rejects(s.patch(a,'vehicle',id,{plateNumber:'TEST'},'"unknown"'),e=>e.statusCode===404);
  });
  for(const [header,status] of [[undefined,428],['"stale"',412],['W/"stale"',412],['*',400]])
    await check(`PATCH precondition ${status} preserves existing data`,async(c,profiles)=>{
      const s=profiles();const id=randomUUID();await s.create(a,'driver',id,{fullName:'TEST'},'*');const before=await state();
      await assert.rejects(s.patch(a,'driver',id,{fullName:'FORBIDDEN'},header),e=>e.statusCode===status);
      assert.equal(await state(),before);
    });
  await check('foreign document reference unavailable and rolled back',async(c,profiles)=>{
    const foreign=await ownedScan(c,b);const s=profiles();const id=randomUUID();
    await assert.rejects(s.create(a,'driver',id,{fullName:'TEST',driverDocumentScanId:foreign},'*'),e=>e.statusCode===409);
    assert.equal((await c.query('SELECT id FROM axiora.driver_profiles WHERE owner_uid=$1 AND id=$2',[a,id])).rowCount,0);
  });
  await check('foreign insurance reference unavailable and rolled back',async(c,profiles)=>{
    const foreign=randomUUID();await c.query('INSERT INTO axiora.insurance_profiles(owner_uid,id) VALUES($1,$2)',[b,foreign]);
    await assert.rejects(profiles().create(a,'vehicle',randomUUID(),{plateNumber:'TEST',insuranceProfileId:foreign},'*'),e=>e.statusCode===409);
  });
  await check('PATCH foreign document rejected; no surviving mutation',async(c,profiles)=>{
    const foreign=await ownedScan(c,b);const s=profiles();const id=randomUUID();
    const p=await s.create(a,'driver',id,{fullName:'TEST'},'*');const before=await state();
    await assert.rejects(s.patch(a,'driver',id,{driverDocumentScanId:foreign},profileETag(p)),e=>e.statusCode===409);
    assert.equal(await state(),before);
  });
  await check('no-op PATCH still changes ETag; existing verification metadata is not promoted or fabricated',async(c,profiles)=>{
    const id=randomUUID();const s=profiles();await s.create(a,'driver',id,{fullName:'TEST'},'*');
    await c.query("UPDATE axiora.driver_profiles SET verification_status='confirmed' WHERE owner_uid=$1 AND id=$2",[a,id]);
    const before=await s.get(a,'driver',id);const after=await s.patch(a,'driver',id,{fullName:'TEST'},profileETag(before));
    assert.notEqual(profileETag(before),profileETag(after));assert.equal(after.profile.verificationStatus,'confirmed');
    assert.equal(after.profile.createdAt,before.profile.createdAt);assert.equal(after.profile.fullName,'TEST');
  });
  await check('owned documents/insurance links, civil dates, aliases, null/absent/empty preservation',async(c,profiles)=>{
    await c.query("SET LOCAL TIME ZONE 'Pacific/Pago_Pago'");const s=profiles();const scan=await ownedScan(c,a);const id=randomUUID();
    const i=await s.create(a,'insurance',id,{companyName:'',insuranceNumber:'TEST',policyHolderName:'TEST INSURED',
      policyType:'TEST TYPE',startDate:'2026-01-01T00:00:00.000',endDate:'2026-12-31',documentScanId:scan},'*');
    assert.equal(i.profile.insuranceNumber,i.profile.contractNumber);assert.equal(i.profile.insuredFullName,i.profile.policyHolderName);
    assert.equal(i.profile.startDate,'2026-01-01T00:00:00.000');
    await s.create(a,'vehicle',id,{plateNumber:'',insuranceProfileId:id,registrationDocumentScanId:scan,firstRegistrationDate:'2000-02-29'},'*');
    const tag=profileETag(i);
    const p=await s.patch(a,'insurance',id,{insuredAddress:null,contractNumber:'',startDate:null},tag);
    assert.equal(p.profile.contractNumber,'');assert.equal(p.profile.insuranceNumber,'');assert.equal(p.profile.startDate,null);
    assert.equal(p.profile.insuredFullName,'TEST INSURED');assert.equal(p.profile.endDate,'2026-12-31T00:00:00.000');
    assert.equal(p.profile.documentScanId,scan);
  });
  await check('conflicting aliases fail without mutation',async(c,profiles)=>{
    const before=await invariant(c);
    await assert.rejects(profiles().create(a,'insurance',randomUUID(),{companyName:'TEST',contractNumber:'A',insuranceNumber:'B'},'*'),e=>e.statusCode===400);
    assert.equal(await invariant(c),before);
  });
  await check('merged date range rejects inconsistent PATCH; preserves persisted profile',async(c,profiles)=>{
    const s=profiles();const id=randomUUID();const p=await s.create(a,'driver',id,{fullName:'',licenseIssueDate:'2020-01-01',licenseExpiryDate:'2030-01-01'},'*');
    const tag=profileETag(p);
    await assert.rejects(s.patch(a,'driver',id,{licenseIssueDate:'2031-01-01'},tag),e=>e.statusCode===400);
  });
  await check('real PostgreSQL failure after INSERT rolls back entire write',async(c,profiles)=>{
    const before=await state();const id=randomUUID();
    await assert.rejects(profiles('AS profile,').create(a,'driver',id,{fullName:'TEST'},'*'),e=>e.statusCode===500);
    assert.equal(await state(),before);
  });
  await check('real PostgreSQL failure after UPDATE rolls back entire write',async(c,profiles)=>{
    const s=profiles();const id=randomUUID();const p=await s.create(a,'driver',id,{fullName:'TEST'},'*');
    const tag=profileETag(p);
    // Fail the second representation read, after the UPDATE has actually run.
    let reads=0;const failing=createProfileService({async connect(){return {release(){},async query(sql,values){
      if(sql==='BEGIN')return c.query('SAVEPOINT failure_tx');
      if(sql==='ROLLBACK')return c.query('ROLLBACK');
      if(sql.includes('AS profile,')&&++reads===2)return c.query('SELECT 1/0');
      return c.query(sql,values);
    }};}});
    const before=await state();await assert.rejects(failing.patch(a,'driver',id,{fullName:'FORBIDDEN'},tag),e=>e.statusCode===500);
    assert.equal(await state(),before);
  });
  await check('profile writes preserve every existing Constat, revision, form, flag, version and ETag',async(c,profiles,constats)=>{
    const s=profiles();const id=randomUUID();const initial=await s.create(a,'driver',id,{fullName:'TEST ORIGINAL'},'*');
    const draft=await constats().create(a,{official_form:{party_a:{driver_first_name:'TEST DECLARED'}}});
    // This newly built fixture carries a non-null frozen snapshot independently
    // of user_primary_profiles. No historical row or selection is changed.
    await c.query(`UPDATE axiora.constat_parties SET profile_owner_uid=$1,driver_profile_id=$3,driver_snapshot=$4
      WHERE owner_uid=$1 AND constat_id=$2 AND side='A'`,[a,draft.id,id,JSON.stringify(initial.profile)]);
    const before=await invariant(c);const original=await constats().get(a,draft.id);const tag=constatETag(original);
    await s.patch(a,'driver',id,{fullName:'TEST NEW'},profileETag(initial));
    await s.create(a,'vehicle',randomUUID(),{plateNumber:'TEST'},'*');
    assert.equal(await invariant(c),before);const after=await constats().get(a,draft.id);
    assert.deepEqual(after,original);assert.equal(constatETag(after),tag);
  });
  await check('HTTP actual session resolution, safe retries and no technical identity writes',async(c,profiles)=>{
    const op=await operator.connect();let app;
    try{
      await op.query('BEGIN');const sessions={};
      for(const status of ['valid','revoked','expired']){
        const token=randomBytes(32).toString('base64url');sessions[status]=token;
        await op.query(`INSERT INTO axiora.auth_sessions(id,user_uid,refresh_hash,family_id,expires_at,auth_version,created_at,revoked_at)
          SELECT $1,uid,$2,$1,clock_timestamp()+$3::interval,auth_version,clock_timestamp()-interval '2 hours',
          CASE WHEN $4 THEN clock_timestamp() ELSE NULL END FROM axiora.users WHERE uid=$5`,
        [randomUUID(),createHash('sha256').update(token).digest('hex'),status==='expired'?'-1 hour':'1 hour',status==='revoked',a]);
      }
      const auth=createAuthService({async connect(){return {query:(sql,values)=>op.query(sql,values),release(){}};}});
      let logs='';app=buildAppWithAuth({app:business,auth:operator},auth,{write(value){logs+=value;}},undefined,profiles());
      const url=`/profiles/driver/${randomUUID()}`;const headers={authorization:`Bearer ${sessions.valid}`,'if-none-match':'*'};
      const response=await app.inject({method:'PUT',url,headers,payload:{fullName:'PRIVATE_TEST_VALUE'}});assert.equal(response.statusCode,201);
      assert.equal(response.headers.etag,'"'+createHash('sha256').update(response.body).digest('hex')+'"');
      for(const field of ['userId','owner_uid','id','createdAt','updatedAt','verificationStatus','isPrimary'])
        assert.equal((await app.inject({method:'PATCH',url,headers:{authorization:headers.authorization,'if-match':response.headers.etag},payload:{[field]:'forged'}})).statusCode,400);
      for(const method of ['PUT','PATCH'])for(const status of ['missing','revoked','expired']){
        const r=await app.inject({method,url,headers:status==='missing'?{}:{authorization:`Bearer ${sessions[status]}`},payload:{fullName:'TEST'}});
        assert.equal(r.statusCode,401);
      }
      assert.ok(!logs.includes('PRIVATE_TEST_VALUE'));for(const token of Object.values(sessions))assert.ok(!logs.includes(token));
      // Retry last: rejected service transaction rolls back all targeted fixtures.
      const retry=await app.inject({method:'PUT',url,headers,payload:{fullName:'FORBIDDEN'}});assert.equal(retry.statusCode,412);
    }finally{if(app)await app.close();await op.query('ROLLBACK');op.release();}
  });
  assert.equal(await state(),baseline,'Historical rows changed');passed++;console.log('PASS exact historical fingerprint and selections unchanged; two existing users only');
}catch{failed++;console.error('FAIL isolated profile-write preflight or preservation; private details suppressed');}
finally{await Promise.all(raw.map(pool=>pool.end()));}
console.log(`RESULT ${passed} PASS / ${failed} FAIL; rollback-only targeted fixtures; no cleanup.`);
if(failed)process.exitCode=1;
