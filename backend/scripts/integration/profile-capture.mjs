// TASK 5C.3-E. Existing cluster only. Every scenario rolls back; no cleanup or provisioning.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { spawnSync } from 'node:child_process';
import { resolve } from 'node:path';
import { randomUUID, randomBytes, createHash } from 'node:crypto';
import { Pool } from 'pg';
import { sandbox, target, approval, loadManifest, guardedPool } from './safety.mjs';
import { createConstatService, constatETag, constatRepresentation } from '../../dist/constats.js';
import { createProfileService, profileKinds } from '../../dist/profiles.js';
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
      // Keep real service transaction boundaries as savepoints inside a rollback-only fixture.
      const serviceFor=(failure='')=>createConstatService({async connect(){return {release(){},async query(sql,values){
        if(sql.startsWith('BEGIN'))return c.query('SAVEPOINT service_tx');
        if(sql==='COMMIT'){
          // Exercise deferred aggregate/revision constraints without committing test fixtures.
          await c.query('SET CONSTRAINTS ALL IMMEDIATE');
          await c.query('SET CONSTRAINTS ALL DEFERRED');
          return c.query('RELEASE SAVEPOINT service_tx');
        }
        if(sql==='ROLLBACK'){await c.query('ROLLBACK');throw new Error('scenario rolled back');}
        if(failure && sql.includes(failure))return c.query('SELECT 1/0');
        return c.query(sql,values);
      }};}});
      await fn(c,serviceFor);
      passed++;process.stdout.write(`PASS ${name}\n`);
    }catch{failed++;process.stderr.write(`FAIL ${name}; private details suppressed\n`);}
    finally{await c.query('ROLLBACK');c.release();}
  };
  // Historical primary selections can be changed only inside the rollback-only transaction.
  const select=async(c,driver=null,vehicle=null,insurance=null)=>c.query(`INSERT INTO axiora.user_primary_profiles
    (owner_uid,driver_profile_id,vehicle_profile_id,insurance_profile_id) VALUES($1,$2,$3,$4)
    ON CONFLICT(owner_uid) DO UPDATE SET driver_profile_id=$2,vehicle_profile_id=$3,insurance_profile_id=$4`,[a,driver,vehicle,insurance]);
  const populate=async c=>{
    const id=randomUUID();
    for(const who of [a,b]){
      await c.query("INSERT INTO axiora.document_scans(owner_uid,id,scan_type) VALUES($1,$2,'other')",[who,id]);
      await c.query(`INSERT INTO axiora.driver_profiles(owner_uid,id,full_name,first_name,last_name,license_number,birth_place,national_id,
        phone_number,address,license_category,date_of_birth,license_issue_date,license_expiry_date,document_scan_id,verification_status,created_at)
        VALUES($1,$2,$3,'Synthetic','Driver','TEST-L','TEST-PLACE','TEST-ID','00000000','TEST-ADDRESS','B','2000-02-29','2020-01-01','2030-01-01',$2,'unverified','2026-01-02T23:04:05.123456Z')`,
        [who,id,who===a?'Synthetic driver A':'Synthetic driver B']);
      await c.query(`INSERT INTO axiora.insurance_profiles(owner_uid,id,contract_number,company_name,attestation_number,company_code,
        insured_full_name,insured_address,contract_type,usage,intermediary_number,class_number,start_date,end_date,issue_date,issue_time,
        issue_place,agency,assistance_name,assistance_phone,assistance_whatsapp,vehicle_make,vehicle_model_or_type,vehicle_serial_number,
        vehicle_registration,fiscal_power,engine_capacity,remarks,document_scan_id,verification_status)
        VALUES($1,$2,'TEST-CONTRACT','TEST-COMPANY','TEST-ATTEST','TEST-CODE','Synthetic insured','TEST-ADDR','TEST-TYPE','TEST-USAGE',
        'TEST-INTERMEDIARY','TEST-CLASS','2026-01-01','2026-12-31','2025-12-31','12:30','TEST-PLACE','TEST-AGENCY','TEST-ASSISTANCE',
        '00000000','00000000','TEST-MAKE','TEST-MODEL','TEST-SERIAL','TEST-REG','5','1000','TEST-REMARKS',$2,'extracted')`,[who,id]);
      await c.query(`INSERT INTO axiora.vehicle_profiles(owner_uid,id,insurance_profile_id,plate_number,vin,brand,model,color,
        first_registration_date,document_scan_id,verification_status)
        VALUES($1,$2,$2,'TEST-PLATE','TEST-VIN','TEST-BRAND','TEST-MODEL','TEST-COLOR','2020-02-29',$2,'confirmed')`,[who,id]);
    }
    await select(c,id,id,id);return id;
  };
  await check('no primary profiles: null references and snapshots',async(c,serviceFor)=>{
    // A null selection is equivalent to an absent primary row, also covered in unit tests.
    await select(c);const d=await serviceFor().create(a,{});
    assert.deepEqual(Object.values(d.party_a_profiles),Array(7).fill(null));
    assert.equal(d.is_auto_filled,false);
    const stored=(await c.query('SELECT is_auto_filled FROM axiora.constats WHERE owner_uid=$1 AND id=$2',[a,d.id])).rows[0];
    assert.equal(stored.is_auto_filled,false);
    const revision=(await c.query('SELECT content FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2',[a,d.id])).rows[0];
    assert.equal(revision.content.is_auto_filled,false);
  });
  for(const kind of ['driver','vehicle','insurance']) {
    await check(`is_auto_filled true with ${kind} only, including unverified profiles`,async(c,serviceFor)=>{
      const id=await populate(c);
      await c.query(`UPDATE axiora.${kind}_profiles SET verification_status='unverified' WHERE owner_uid=$1 AND id=$2`,[a,id]);
      await select(c,kind==='driver'?id:null,kind==='vehicle'?id:null,kind==='insurance'?id:null);
      const d=await serviceFor().create(a,{});
      assert.equal(d.is_auto_filled,true);assert.equal(d.version,1);
      const stored=(await c.query('SELECT is_auto_filled FROM axiora.constats WHERE owner_uid=$1 AND id=$2',[a,d.id])).rows[0];
      assert.equal(stored.is_auto_filled,true);
      const revision=(await c.query('SELECT content,content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2',[a,d.id])).rows[0];
      assert.deepEqual(revision.content,JSON.parse(JSON.stringify(d)));
      assert.equal(revision.content_sha256,createHash('sha256').update(JSON.stringify(d)).digest('hex'));
      assert.notEqual(constatETag(d),constatETag({...d,is_auto_filled:false}));
    });
  }
  await check('three owner-scoped captures, ID collisions, aliases, dates and revision zero',async(c,serviceFor)=>{
    const id=await populate(c);await c.query("SET LOCAL TIME ZONE 'Pacific/Pago_Pago'");
    const d=await serviceFor().create(a,{});const p=d.party_a_profiles;
    assert.equal(d.is_auto_filled,true);assert.equal(d.version,1);
    assert.equal(p.driver_profile_id,id);assert.equal(p.profile_owner_uid,a);
    assert.equal(p.driver_snapshot.fullName,'Synthetic driver A');
    assert.equal(p.driver_snapshot.dateOfBirth,'2000-02-29T00:00:00.000');
    assert.equal(p.driver_snapshot.createdAt,'2026-01-02T23:04:05.123456Z');
    assert.equal(p.vehicle_snapshot.firstRegistrationDate,'2020-02-29T00:00:00.000');
    const i=p.insurance_snapshot;
    for(const [x,y] of [['contractNumber','insuranceNumber'],['insuredFullName','policyHolderName'],['contractType','policyType']])assert.equal(i[x],i[y]);
    assert.equal(i.documentScanId,id);assert.equal(i.vehicleSerialNumber,'TEST-SERIAL');
    assert.equal(i.startDate,'2026-01-01T00:00:00.000');
    assert.deepEqual([p.driver_snapshot.verificationStatus,p.vehicle_snapshot.verificationStatus,i.verificationStatus],['unverified','confirmed','extracted']);
    const revision=(await c.query('SELECT content,content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2',[a,d.id])).rows[0];
    assert.deepEqual(revision.content,JSON.parse(JSON.stringify(d)));
    assert.equal(revision.content_sha256,createHash('sha256').update(JSON.stringify(d)).digest('hex'));
    assert.equal(constatETag(d),'"'+createHash('sha256').update(constatRepresentation(d)).digest('hex')+'"');
    const bParty=(await c.query("SELECT driver_snapshot,vehicle_snapshot,insurance_snapshot,target_insurance_snapshot,confirmed_insurance_snapshot FROM axiora.constat_parties WHERE owner_uid=$1 AND constat_id=$2 AND side='B'",[a,d.id])).rows[0];
    assert.ok(Object.values(bParty).every(v=>v===null));
  });
  await check('partial unverified profile accepted without official form hydration',async(c,serviceFor)=>{
    const id=randomUUID();await c.query('INSERT INTO axiora.driver_profiles(owner_uid,id) VALUES($1,$2)',[a,id]);await select(c,id);
    const d=await serviceFor().create(a,{official_form:{party_a:{driver_first_name:'Declared',insured_first_name:'Distinct insured'},party_b:{brand:'Declared B'}}});
    assert.equal(d.party_a_profiles.driver_snapshot.fullName,'');assert.equal(d.party_a_profiles.vehicle_snapshot,null);
    assert.equal(d.official_form.party_a.driver_first_name,'Declared');assert.equal(d.official_form.party_a.insured_first_name,'Distinct insured');
    assert.equal(d.official_form.party_a.license_number,null);assert.equal(d.official_form.party_b.brand,'Declared B');
  });
  await check('foreign primary profile rejected by composite FK',async(c)=>{
    const id=randomUUID();await c.query('INSERT INTO axiora.driver_profiles(owner_uid,id) VALUES($1,$2)',[b,id]);
    await c.query('SAVEPOINT invalid_reference');
    await assert.rejects(select(c,id),e=>e.code==='23503');
    // Guard permits only a full rollback after a SQL error. No writes survive.
    await c.query('ROLLBACK');
  });
  await check('foreign document reference rejected by composite FK',async c=>{
    const id=randomUUID();await c.query("INSERT INTO axiora.document_scans(owner_uid,id,scan_type) VALUES($1,$2,'other')",[b,id]);
    await assert.rejects(c.query('INSERT INTO axiora.driver_profiles(owner_uid,id,document_scan_id) VALUES($1,$2,$2)',[a,id]),e=>e.code==='23503');
    await c.query('ROLLBACK');
  });
  await check('GET/PATCH never recapture; profile changes preserve initial revision and ETag',async(c,serviceFor)=>{
    const id=await populate(c);const service=serviceFor();const d=await service.create(a,{});
    const initial=(await c.query('SELECT content,content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2',[a,d.id])).rows;
    await c.query("UPDATE axiora.driver_profiles SET full_name='Changed synthetic profile' WHERE owner_uid=$1 AND id=$2",[a,id]);
    const get=await service.get(a,d.id);assert.deepEqual(get,d);assert.equal(constatETag(get),constatETag(d));
    const patch=await service.patch(a,d.id,{notes:'TEST'},constatETag(d));assert.deepEqual(patch.party_a_profiles,d.party_a_profiles);
    assert.equal(patch.is_auto_filled,true);
    assert.deepEqual((await c.query('SELECT content,content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2',[a,d.id])).rows,initial);
  });
  await check('historical false with captured profiles survives GET/PATCH without recalculation',async(c,serviceFor)=>{
    await populate(c);const service=serviceFor();const d=await service.create(a,{});
    await c.query('UPDATE axiora.constats SET is_auto_filled=false,version=version+1 WHERE owner_uid=$1 AND id=$2',[a,d.id]);
    const initial=(await c.query('SELECT content,content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2',[a,d.id])).rows;
    await select(c);
    const current=await service.get(a,d.id);assert.equal(current.is_auto_filled,false);
    assert.deepEqual(current.party_a_profiles,d.party_a_profiles);
    const patch=await service.patch(a,d.id,{notes:'TEST ordinary edit'},constatETag(current));
    assert.equal(patch.is_auto_filled,false);
    assert.deepEqual((await c.query('SELECT content,content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2',[a,d.id])).rows,initial);
  });
  for(const fragment of ['INSERT INTO axiora.constats ', 'UPDATE axiora.constat_parties SET profile_owner_uid','INSERT INTO axiora.constat_revisions']){
    await check(`complete rollback on injected SQL failure: ${fragment}`,async(c,serviceFor)=>{
      await populate(c);
      const before=await state();
      await assert.rejects(serviceFor(fragment).create(a,{}),e=>e.statusCode===500);
      // All changes, including the uncommitted profiles, have rolled back.
      assert.equal(await state(),before);
    });
  }
  const reader=c=>createProfileService({async connect(){return {query:(sql,values)=>c.query(sql,values),release(){}};}});
  const localState=async c=>{
    // Runtime role deliberately cannot read authentication secrets. Fingerprint all
    // profile/selection and constat aggregate rows visible inside this transaction.
    const tables=['driver_profiles','vehicle_profiles','insurance_profiles','user_primary_profiles',
      'constats','constat_parties','constat_revisions','official_forms','official_form_parties',
      'constat_party_circumstances','constat_witnesses','constat_scan_links'].map(tablename=>({tablename}));
    const hash=createHash('sha256');
    for(const {tablename} of tables){
      assert.match(tablename,/^[a-z_]+$/);
      hash.update(tablename);hash.update(JSON.stringify((await c.query(`SELECT row_to_json(t)::text value FROM axiora.${tablename} t`)).rows.map(r=>r.value).sort()));
    }
    return hash.digest('hex');
  };
  await check('H1 all profile kinds: own/colliding IDs, aliases, civil dates, verification and no mutation',async(c,serviceFor)=>{
    await c.query("SET LOCAL TIME ZONE 'Pacific/Kiritimati'");
    const id=await populate(c);const draft=await serviceFor().create(a,{});const before=await localState(c);
    const service=reader(c);const primary=await service.primary(a);
    for(const kind of profileKinds){
      const own=await service.get(a,kind,id);const other=await service.get(b,kind,id);
      assert.equal(own.profile.userId,a);assert.equal(other.profile.userId,b);
      assert.equal(own.profile.isPrimary,true);
      assert.deepEqual(primary.primary[kind],{id,profile:own.profile});
    }
    assert.equal((await service.get(a,'driver',id)).profile.dateOfBirth,'2000-02-29T00:00:00.000');
    const insurance=(await service.get(a,'insurance',id)).profile;
    for(const [x,y] of [['contractNumber','insuranceNumber'],['insuredFullName','policyHolderName'],['contractType','policyType']])assert.equal(insurance[x],insurance[y]);
    assert.equal(insurance.startDate,'2026-01-01T00:00:00.000');assert.equal(insurance.verificationStatus,'extracted');
    assert.equal((await service.get(a,'driver',id)).profile.verificationStatus,'unverified');
    assert.deepEqual(await serviceFor().get(a,draft.id),draft);
    assert.equal(await localState(c),before);
  });
  await check('H1 foreign and missing IDs return identical 404 for all kinds',async c=>{
    const service=reader(c);const id=randomUUID();
    for(const kind of profileKinds){
      await c.query(`INSERT INTO axiora.${kind}_profiles(owner_uid,id) VALUES($1,$2)`,[b,id]);
      for(const ref of [id,randomUUID()])await assert.rejects(service.get(a,kind,ref),e=>e.statusCode===404&&e.message==='Profile not found');
    }
  });
  await check('H1 partial primary stays null, nonprimary read does not auto-select',async c=>{
    const id=await populate(c);await select(c,id);const service=reader(c);const before=await localState(c);
    const p=await service.primary(a);assert.equal(p.primary.driver.id,id);
    for(const kind of ['vehicle','insurance']){
      assert.deepEqual(p.primary[kind],{id:null,profile:null});
      assert.equal((await service.get(a,kind,id)).profile.isPrimary,false);
    }
    assert.equal(await localState(c),before);
  });
  await check('H1 explicit null selection preserves existing unselected profiles',async c=>{
    const id=await populate(c);await select(c);const service=reader(c);const before=await localState(c);
    const p=await service.primary(a);
    for(const kind of profileKinds){assert.deepEqual(p.primary[kind],{id:null,profile:null});assert.equal((await service.get(a,kind,id)).profile.isPrimary,false);}
    assert.equal(await localState(c),before);
  });
  await check('H1 absent primary row stays absent',async c=>{
    // Existing fixtures may already contain A/B primary rows. Select an actually absent
    // row without deleting fixtures; SQL owner is still only a service argument here.
    const owner='synthetic-absent-'+randomUUID();const before=await localState(c);
    const p=await reader(c).primary(owner);for(const kind of profileKinds)assert.deepEqual(p.primary[kind],{id:null,profile:null});
    assert.equal(await localState(c),before);
  });
  await check('H1 HTTP with real session resolution: valid, missing, expired/revoked; strong ETag and no GET mutations',async c=>{
    const id=await populate(c);const op=await operator.connect();let app;
    try{
      await op.query('BEGIN');const sessions={};
      for(const state of ['valid','expired','revoked']){
        const token=randomBytes(32).toString('base64url');sessions[state]=token;
        await op.query(`INSERT INTO axiora.auth_sessions(id,user_uid,refresh_hash,family_id,expires_at,auth_version,created_at,revoked_at)
          SELECT $1,uid,$2,$1,clock_timestamp()+$3::interval,auth_version,clock_timestamp()-interval '2 hours',
          CASE WHEN $4 THEN clock_timestamp() ELSE NULL END FROM axiora.users WHERE uid=$5`,
          [randomUUID(),createHash('sha256').update(token).digest('hex'),state==='expired'?'-1 hour':'1 hour',state==='revoked',a]);
      }
      const auth=createAuthService({async connect(){return {query:(sql,values)=>op.query(sql,values),release(){}};}});
      let logs='';app=buildAppWithAuth({app:business,auth:operator},auth,{write(value){logs+=value;}},undefined,reader(c));
      const before=await localState(c);
      for(const url of [`/profiles/driver/${id}`,'/profiles/primary']){
        const r=await app.inject({url,headers:{authorization:`Bearer ${sessions.valid}`}});
        assert.equal(r.statusCode,200);assert.equal(r.headers['cache-control'],'no-store');
        assert.equal(r.headers.etag,'"'+createHash('sha256').update(r.body).digest('hex')+'"');
        assert.equal((await app.inject({url})).statusCode,401);
        for(const state of ['expired','revoked'])assert.equal((await app.inject({url,headers:{authorization:`Bearer ${sessions[state]}`}})).statusCode,401);
      }
      assert.equal(await localState(c),before);assert.ok(!logs.includes(id));
      for(const token of Object.values(sessions))assert.ok(!logs.includes(token));
    }finally{if(app)await app.close();await op.query('ROLLBACK');op.release();}
  });
  assert.equal(await state(),baseline,'Historical rows changed');
  passed++;console.log('PASS exact historical row fingerprint unchanged; two existing users only');
}catch{failed++;console.error('FAIL isolated profile preflight or preservation; private details suppressed');}
finally{await Promise.all(raw.map(pool=>pool.end()));}
console.log(`RESULT ${passed} PASS / ${failed} FAIL; rollback-only fixtures; no cleanup.`);
if(failed)process.exitCode=1;
