// Targeted contract handoff campaign only. Does NOT provision or repeat the Evidence campaign.
import assert from 'node:assert/strict';
import { randomUUID,randomBytes,createHash } from 'node:crypto';
import { readFile,writeFile,readdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { load,secrets,rawPool,identity,guarded,home,root,lastSqlFailure } from './disposable-safety.mjs';
import { buildAppWithAuth } from '../../dist/app.js';
import { createAuthService } from '../../dist/auth.js';
import { createConstatService } from '../../dist/constats.js';
import { createProfileService } from '../../dist/profiles.js';
import { createWorkflowService } from '../../dist/workflow.js';
assert.deepEqual(process.argv.slice(2),['--execute-disposable-contracts']);
const runId=randomUUID(),checks=[],pools=[];let app,stage='identity';
try {
 const m=await load(),s=await secrets(),op=rawPool('axiora_disposable_operator',s.operator);pools.push(op);await identity(op,'axiora_disposable_operator',m,true);
 const make=(role,key)=>{const p=rawPool(role,s[key]);pools.push(p);return guarded(p,role,m,op);};
 const business=make('axiora_app','app'),auth=make('axiora_auth','auth');
 const history=(await op.query('SELECT version,filename,sha256 FROM axiora.schema_migrations ORDER BY version')).rows;assert.equal(history.length,10);assert.deepEqual(history.slice(0,7),m.sourceMigrations);
 for(const e of history)assert.equal(createHash('sha256').update(await readFile(resolve(root,e.version<=7?'docs/migration/sql/'+e.filename:e.filename))).digest('hex'),e.sha256);
 const baseline=new Map();const tables=(await op.query("SELECT tablename FROM pg_tables WHERE schemaname='axiora' ORDER BY tablename")).rows;
 const rowHashes=async(table)=>(await op.query(`SELECT encode(sha256(convert_to(row_to_json(t)::text,'UTF8')),'hex') h FROM axiora."${table}" t`)).rows.map(r=>r.h);
 for(const {tablename} of tables){assert.match(tablename,/^[a-z_]+$/);baseline.set(tablename,await rowHashes(tablename));}
 const files=new Map();
 async function remember(directory){for(const e of await readdir(directory,{withFileTypes:true})){const p=resolve(directory,e.name);assert(!e.isSymbolicLink());if(e.isDirectory())await remember(p);else files.set(p,createHash('sha256').update(await readFile(p)).digest('hex'));}}
 await remember(resolve(home,'evidence'));
 for(const f of await readdir(home))if(/^(sql-results-|sql-failure-|contract-results-|contract-failure-|v00[89]-results|v010-results|validation-final|credentials\.dpapi)/.test(f))files.set(resolve(home,f),createHash('sha256').update(await readFile(resolve(home,f))).digest('hex'));
 let failProfileId;
 const profilePool={async connect(){
  const client=await business.connect();
  return {...client,async query(sql,args){
   if(sql.startsWith('INSERT INTO axiora.insurance_profiles') && args[1]===failProfileId)
    await client.query('SELECT 1/0');
   return client.query(sql,args);
  }};
 }};
 app=buildAppWithAuth({app:business,auth},createAuthService(auth),{write(){}},createConstatService(business),createProfileService(profilePool),undefined,createWorkflowService(business));
 async function check(name,fn){stage=name;await fn();checks.push({name,status:'PASS'});console.log('PASS '+name);}
 const req=(method,url,actor,payload,headers={},remoteAddress)=>app.inject({method,url,remoteAddress,headers:{...(actor?{authorization:'Bearer '+actor.token}:{}),...headers},...(payload===undefined?{}:{payload})});
 const expected=(r,status)=>{assert.equal(r.statusCode,status,`HTTP expected ${status}, actual ${r.statusCode}`);return r;};
 const accounts=[],password=randomBytes(32).toString('hex');
 await check('unchanged Auth: synthetic actors login by email, never by contract',async()=>{
  for(const [index,side] of ['a','b','c','third','race-e','race-f','retry'].entries()){
   const email=`contract-${side}-${runId}@axiora.invalid`,peer=`192.0.2.${index+1}`;
   expected(await req('POST','/auth/register',null,{email,password},{},peer),202);
   const r=expected(await req('POST','/auth/login',null,{email,password},{},peer),200).json();
   accounts.push({uid:r.user.uid,token:r.token});
  }
 });
 const [A,B,C,T,E,F,R]=accounts,points=[{x:0.2,y:0.3,startsStroke:true}];
 let active=`  000ab/stra\u00dfe-${runId}  `;
 const normalize=key=>key.trim().toUpperCase();
 const link=(key,uid)=>op.query("INSERT INTO axiora.insurance_user_links(normalized_number,original_number,owner_uid,status) VALUES($1,$1,$2,'active')",[key,uid]);
 const profilePath=id=>'/profiles/insurance/'+id;
 const put=(actor,id,data)=>req('PUT',profilePath(id),actor,data,{'if-none-match':'*'});
 const registry=uid=>op.query(
  'SELECT normalized_number,original_number,status FROM axiora.insurance_user_links WHERE owner_uid=$1 ORDER BY normalized_number',[uid]
 ).then(r=>r.rows);
 const primaryId=randomUUID();
 let saved;
 await check('authenticated insurance creation claims only the caller contract; attestation stays separate',async()=>{
  const data={contractNumber:active.trim(),attestationNumber:'ATTESTATION-TEST',companyName:'SYNTHETIC'};
  expected(await put(null,primaryId,data),401);
  for(const forged of [{user_uid:T.uid},{owner_uid:T.uid},{userId:T.uid}])
   expected(await put(B,primaryId,{...data,...forged}),400);
  assert.deepEqual(await registry(B.uid),[]);
  assert.deepEqual(await registry(T.uid),[]);
  saved=expected(await put(B,primaryId,data),201);
  assert.deepEqual(await registry(B.uid),[{normalized_number:normalize(active),original_number:active.trim(),status:'active'}]);
  assert.equal(saved.json().profile.userId,B.uid);
  assert.equal(saved.json().profile.verificationStatus,'unverified');
  assert.equal(saved.json().profile.attestationNumber,data.attestationNumber);
  expected(await req('GET',profilePath(primaryId),T),404);
  expected(await req('PATCH',profilePath(primaryId),T,{contractNumber:active},{'if-match':saved.headers.etag}),404);
  expected(await put(B,primaryId,data),412);
  active=normalize(active);
 });
 await check('canonical collisions and inconsistent second contracts do not create profiles or disclose owners',async()=>{
  const id=randomUUID();
  const conflict=expected(await put(T,id,{companyName:'SYNTHETIC',contractNumber:' '+active.toLowerCase()+' '}),409).json();
  assert.deepEqual(conflict,{error:'Insurance contract could not be registered'});
  assert.deepEqual(expected(await put(B,id,{companyName:'SYNTHETIC',contractNumber:'OTHER-'+runId}),409).json(),conflict);
  for(const actor of [B,T]) expected(await req('GET',profilePath(id),actor),404);
  assert.deepEqual(await registry(T.uid),[]);
 });
 await check('competing owners and competing numbers for one owner yield one atomic winner each',async()=>{
  const claim=async(candidates)=>{
   const tries=candidates.map(([actor,number])=>({actor,number,id:randomUUID()}));
   const replies=await Promise.all(tries.map(({actor,number,id})=>put(actor,id,{companyName:'SYNTHETIC',contractNumber:number})));
   assert.deepEqual(replies.map(r=>r.statusCode).sort(),[201,409]);
   for(const [index,{actor,id}] of tries.entries()){
    expected(await req('GET',profilePath(id),actor),replies[index].statusCode===201?200:404);
   }
   return tries[replies.findIndex(r=>r.statusCode===409)].actor;
  };
  const number='RACE-'+runId;
  const loser=await claim([[E,number],[F,number.toLowerCase()]]);
  assert.deepEqual(await registry(loser.uid),[]);
  await claim([[loser,'ONE-'+runId],[loser,'TWO-'+runId]]);
  assert.equal((await registry(loser.uid)).length,1);
 });
 await check('real SQL failure after link INSERT rolls back both writes and permits retry',async()=>{
  const id=randomUUID(),number='ROLLBACK-'+runId;
  const payload={companyName:'SYNTHETIC',contractNumber:number};
  failProfileId=id;
  try{expected(await put(R,id,payload),500);}
  finally{failProfileId=undefined;}
  assert.equal(lastSqlFailure?.code,'22012');
  expected(await req('GET',profilePath(id),R),404);
  assert.deepEqual(await registry(R.uid),[]);
  expected(await put(R,id,payload),201);
  assert.deepEqual(await registry(R.uid),[{normalized_number:normalize(number),original_number:number,status:'active'}]);
 });
 await check('primary selection and ordinary edits preserve the link, contract and ETag preconditions',async()=>{
  const selection=expected(await req('GET','/profiles/primary',B),200);
  expected(await req('PATCH','/profiles/primary',B,{insurance:primaryId},{'if-match':selection.headers.etag}),200);
  const selected=expected(await req('GET',profilePath(primaryId),B),200);
  assert.equal(selected.json().profile.isPrimary,true);
  assert.notEqual(selected.headers.etag,saved.headers.etag);
  assert.equal(selected.json().profile.contractNumber,saved.json().profile.contractNumber);
  const edit={companyName:'SYNTHETIC-EDIT'};
  const patch=(data,tag=selected.headers.etag)=>req('PATCH',profilePath(primaryId),B,data,{'if-match':tag});
  expected(await patch(edit,saved.headers.etag),412);
  for(const number of ['UNAUTHORIZED-'+runId,null,'']) expected(await patch({contractNumber:number}),409);
  const updated=expected(await patch({...edit,contractNumber:active}),200);
  assert.equal(updated.json().profile.contractNumber,saved.json().profile.contractNumber);
  assert.equal(updated.json().profile.isPrimary,true);
  assert.equal(updated.json().profile.companyName,edit.companyName);
  assert.deepEqual(await registry(B.uid),[{normalized_number:active,original_number:saved.json().profile.contractNumber,status:'active'}]);
 });

 async function draft(contract){return expected(await req('POST','/constats',A,{official_form:{party_b:{insurance_number:contract}}}),201).json().constat.id;}
 async function signA(id){expected(await req('POST',`/constats/${id}/signature`,A,{side:'A',revision:0,points}),200);}
 const submit=(id,key=randomUUID())=>req('POST',`/constats/${id}/submit`,A,{idempotencyKey:key});
 const header=id=>req('GET',`/constats/${id}`,A);
 const party=id=>op.query("SELECT user_uid,target_insurance_snapshot FROM axiora.constat_parties WHERE owner_uid=$1 AND constat_id=$2 AND side='B'",[A.uid,id]).then(r=>r.rows[0]);
 const notifications=id=>op.query('SELECT recipient_uid,event_id FROM axiora.notifications WHERE owner_uid=$1 AND constat_id=$2',[A.uid,id]).then(r=>r.rows);
 async function failContract(contract){const c=await draft(contract);await signA(c);const r=expected(await submit(c),409);assert.equal((await party(c)).user_uid,null);assert.equal((await notifications(c)).length,0);assert.equal((await header(c)).json().constat.status,'draft');return r.json();}
 async function replacement(c,oldKey,newKey,owner=B.uid){
  const id=randomUUID();
  // Controlled fixture of an already-approved change, not an administrative API/test.
  await c.query(`INSERT INTO axiora.insurance_change_requests(id,user_uid,old_normalized_number,requested_normalized_number,status,reviewed_by,reviewed_at)
    VALUES($1,$2,$3,$4,'approved',$5,clock_timestamp())`,[id,owner,oldKey,newKey,A.uid]);
  await c.query("UPDATE axiora.insurance_user_links SET status='changed',replaced_by=$2,changed_by_request_id=$3,changed_at=clock_timestamp() WHERE normalized_number=$1",[oldKey,newKey,id]);
  await c.query("INSERT INTO axiora.insurance_user_links(normalized_number,original_number,owner_uid,status) VALUES($1,$1,$2,'active')",[newKey,owner]);
 }
 async function replaceActive(){const next='NEXT-'+randomUUID().toUpperCase(),c=await op.connect();try{await identity(c,'axiora_disposable_operator',m,true);await c.query('BEGIN');await replacement(c,active,next);await c.query('COMMIT');active=next;}catch(e){await c.query('ROLLBACK');throw e;}finally{c.release();}}
 let originalId,originalSnapshot,originalHash;
 await check('contract canonicalization: whitespace Unicode case, separators and leading zeros preserved',async()=>{
  for(const value of ['\uFEFF\u00a0000ab/stra\u00dfe\u3000','001-a b','i\u0131\u03c2'])assert.equal((await business.query('SELECT axiora.canonical_insurance_contract($1) key',[value])).rows[0].key,normalize(value));
  originalId=await draft(normalize(active).toLowerCase());await signA(originalId);expected(await submit(originalId),200);
  const p=await party(originalId);assert.equal(p.user_uid,B.uid);assert.equal(p.target_insurance_snapshot.normalizedContractNumber,normalize(active));assert.equal(p.target_insurance_snapshot.contractNumber,normalize(active).toLowerCase());
  originalSnapshot=p.target_insurance_snapshot;
  originalHash=(await op.query('SELECT content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2 AND revision=1',[A.uid,originalId])).rows[0].content_sha256;
 });
 await check('notification goes only to associated B, no public lookup or contract authentication',async()=>{
  assert.deepEqual((await notifications(originalId)).map(r=>r.recipient_uid),[B.uid]);
  assert(expected(await req('GET','/notifications',B),200).json().notifications.some(n=>n.constat_id===originalId));
  for(const actor of [A,T]) assert(!expected(await req('GET','/notifications',actor),200).json().notifications.some(n=>n.constat_id===originalId));
  expected(await req('POST',`/constats/${A.uid}/${originalId}/response`,B,{decision:'accepted',idempotencyKey:randomUUID()}),409);
  expected(await req('GET','/users/by-contract/'+encodeURIComponent(active),null),404);
  expected(await req('POST','/auth/login',null,{email:normalize(active),password}),401);
  expected(await req('GET',`/constats/${A.uid}/${originalId}/party-view`,T),404);
  expected(await req('POST',`/constats/${A.uid}/${originalId}/signature`,T,{side:'B',revision:1,points}),403);
 });
 let generic;
 await check('unknown/unregistered contract: generic rejection, draft and data preserved, no notification',async()=>{generic=await failContract('UNREGISTERED-'+randomUUID());});
 await check('an attestation alone does not resolve B; a blank legacy profile can declare its first contract',async()=>{
  const number='ATTESTATION-ONLY-'+runId,id=randomUUID();
  const profile=expected(await put(T,id,{attestationNumber:number,companyName:'SYNTHETIC'}),201);
  assert.deepEqual(await failContract(number),generic);
  const contract='DECLARED-'+runId;
  const updated=expected(await req('PATCH',profilePath(id),T,{contractNumber:contract},{'if-match':profile.headers.etag}),200);
  assert.equal(updated.json().profile.attestationNumber,number);
  assert.equal(updated.json().profile.verificationStatus,'unverified');
  assert.deepEqual(await registry(T.uid),[{normalized_number:normalize(contract),original_number:contract,status:'active'}]);
 });
 await check('UID supplied by A rejected; prebound other participant never overwritten',async()=>{
  expected(await req('POST','/constats',A,{official_form:{party_b:{insurance_number:active,user_uid:T.uid}}}),400);
  const c=await draft(active);await signA(c);await op.query("UPDATE axiora.constat_parties SET user_uid=$3 WHERE owner_uid=$1 AND constat_id=$2 AND side='B'",[A.uid,c,T.uid]);
  assert.deepEqual(expected(await submit(c),409).json(),generic);assert.equal((await party(c)).user_uid,T.uid);assert.equal((await notifications(c)).length,0);
 });
 await check('inactive account and self-assignment use the same safe failure',async()=>{
  const other='DISABLED-'+runId,self='SELF-'+runId;await link(other,C.uid);await link(self,A.uid);
  await op.query("UPDATE axiora.users SET account_status='disabled' WHERE uid=$1",[C.uid]);
  assert.deepEqual(await failContract(other),generic);assert.deepEqual(await failContract(self),generic);
 });
 await check('database rejects canonical collision, second active contract per owner and missing user',async()=>{
  await assert.rejects(link(normalize(active),T.uid),e=>e.code==='23505');
  await assert.rejects(link('SECOND-'+randomUUID(),B.uid),e=>e.code==='23505');
  await assert.rejects(link('NO-USER-'+randomUUID(),'missing-'+randomUUID()),e=>e.code==='23503');
  await assert.rejects(auth.query('SELECT * FROM axiora.insurance_user_links'),e=>e.code==='42501');
  await assert.rejects(auth.query("SELECT axiora.canonical_insurance_contract('guess')"),e=>e.code==='42501');
 });
 let retired;
 await check('atomic contract replacement retains UID and old registration, without administrative feature',async()=>{
  retired=active;await replaceActive();
  const old=(await op.query('SELECT status,replaced_by,owner_uid FROM axiora.insurance_user_links WHERE normalized_number=$1',[retired])).rows[0];assert.equal(old.status,'changed');assert.equal(old.replaced_by,active);assert.equal(old.owner_uid,B.uid);
  await assert.rejects(op.query('UPDATE axiora.insurance_user_links SET owner_uid=$2 WHERE normalized_number=$1',[retired,T.uid]),e=>e.code==='23514');
  await assert.rejects(link(normalize(retired),T.uid),e=>e.code==='23505');
 });
 await check('replaced contract is not followed or reassigned; error indistinguishable from unknown',async()=>{assert.deepEqual(await failContract(retired),generic);});
 await check('historical participants/contract/revision stay fixed; B authenticates by UID after change',async()=>{
  assert.deepEqual((await party(originalId)).target_insurance_snapshot,originalSnapshot);
  assert.equal((await party(originalId)).user_uid,B.uid);
  assert.equal((await op.query('SELECT content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2 AND revision=1',[A.uid,originalId])).rows[0].content_sha256,originalHash);
  expected(await req('GET',`/constats/${A.uid}/${originalId}/party-view`,B),200);
  expected(await req('POST',`/constats/${A.uid}/${originalId}/signature`,B,{side:'B',revision:1,points}),200);
  const key=randomUUID(),payload={decision:'accepted',reason:'synthetic',idempotencyKey:key};
  expected(await req('POST',`/constats/${A.uid}/${originalId}/response`,B,payload),200);expected(await req('POST',`/constats/${A.uid}/${originalId}/response`,B,payload),200);
  expected(await req('POST',`/constats/${A.uid}/${originalId}/response`,T,payload),403);
 });
 await check('replacement between entry and submission: reject old key; edit and renewed A consent required',async()=>{
  const c=await draft(active);await signA(c);await replaceActive();assert.deepEqual(expected(await submit(c),409).json(),generic);
  const r=await header(c);expected(await req('PATCH',`/constats/${c}`,A,{official_form:{party_b:{insurance_number:active}}},{'if-match':r.headers.etag}),200);
  expected(await submit(c),409);await signA(c);expected(await submit(c),200);assert.equal((await party(c)).user_uid,B.uid);
 });
 await check('concurrent submissions and replay: one association, revision and notification per constat',async()=>{
  const c=await draft(active);await signA(c);const key=randomUUID();const replies=await Promise.all(Array.from({length:4},()=>submit(c,key)));assert(replies.every(r=>r.statusCode===200));
  assert.equal((await notifications(c)).length,1);assert.equal(Number((await op.query('SELECT count(*) FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2',[A.uid,c])).rows[0].count),2);
 });
 await check('registry replacement racing handoff waits; changed contract rejected without wrong notification',async()=>{
  const c=await draft(active);await signA(c);const lock=await op.connect();
  try {
   await identity(lock,'axiora_disposable_operator',m,true);await lock.query('BEGIN');await lock.query('SELECT normalized_number FROM axiora.insurance_user_links WHERE normalized_number=$1 FOR UPDATE',[active]);
   let done=false;const pending=submit(c).then(r=>{done=true;return r;});
   let waiting=false;
   for(let i=0;i<100;i++){const r=await op.query("SELECT 1 FROM pg_stat_activity WHERE datname=$1 AND usename='axiora_app' AND wait_event_type='Lock' AND query LIKE '%FROM axiora.insurance_user_links l%'",[m.target.database]);if(r.rowCount){waiting=true;break;}await new Promise(r=>setTimeout(r,25));}
   assert(waiting && !done,'handoff must actually wait for registry lock');
   const next='RACE-'+randomUUID().toUpperCase();await replacement(lock,active,next);await lock.query('COMMIT');active=next;
   expected(await pending,409);assert.equal((await party(c)).user_uid,null);assert.equal((await notifications(c)).length,0);
  }finally{await lock.query('ROLLBACK').catch(()=>{});lock.release();}
 });
 await check('deferred replacement FK still rejects a missing target at commit and preserves the old active link',async()=>{
  const c=await op.connect();
  try {
   await identity(c,'axiora_disposable_operator',m,true);await c.query('BEGIN');
   const missing='BROKEN-'+randomUUID(),requestId=randomUUID();
   await c.query("INSERT INTO axiora.insurance_change_requests(id,user_uid,old_normalized_number,requested_normalized_number,status,reviewed_by,reviewed_at) VALUES($1,$2,$3,$4,'approved',$2,clock_timestamp())",[requestId,B.uid,active,missing]);
   await c.query("UPDATE axiora.insurance_user_links SET status='changed',replaced_by=$2,changed_by_request_id=$3,changed_at=clock_timestamp() WHERE normalized_number=$1",[active,missing,requestId]);
   await assert.rejects(c.query('COMMIT'),e=>e.code==='23503');await c.query('ROLLBACK');
   assert.equal((await op.query('SELECT status FROM axiora.insurance_user_links WHERE normalized_number=$1',[active])).rows[0].status,'active');
  }finally{await c.query('ROLLBACK').catch(()=>{});c.release();}
 });
 await check('correction A resubmission keeps the original B contract across a later registry change',async()=>{
  const c=await draft(active);await signA(c);expected(await submit(c),200);const snapshot=(await party(c)).target_insurance_snapshot;
  expected(await req('POST',`/constats/${A.uid}/${c}/response`,B,{decision:'correction',reason:'synthetic correction',idempotencyKey:randomUUID()}),200);
  await replaceActive();const r=await header(c),old=r.json().constat;
  const body={payload:{notes:'synthetic correction'},requestId:old.corrections[0].id,baseRevision:1,signature:points,idempotencyKey:randomUUID()};
  expected(await req('POST',`/constats/${c}/correction-resubmit`,A,body,{'if-match':r.headers.etag}),200);
  assert.deepEqual((await party(c)).target_insurance_snapshot,snapshot);assert.equal((await party(c)).user_uid,B.uid);
  expected(await req('POST',`/constats/${A.uid}/${c}/signature`,B,{side:'B',revision:2,points}),200);
  expected(await req('POST',`/constats/${A.uid}/${c}/response`,B,{decision:'accepted',idempotencyKey:randomUUID()}),200);
  assert((await notifications(c)).every(n=>n.recipient_uid===A.uid||n.recipient_uid===B.uid));
 });
 await check('database prevents later participant, snapshot and submitted contract rewrites',async()=>{
  const c=await draft(active);await signA(c);expected(await submit(c),200);
  for(const [sql,v] of [
   ["UPDATE axiora.constat_parties SET user_uid=$3 WHERE owner_uid=$1 AND constat_id=$2 AND side='B'",[A.uid,c,T.uid]],
   ["UPDATE axiora.constat_parties SET target_insurance_snapshot='{}'::jsonb WHERE owner_uid=$1 AND constat_id=$2 AND side='B'",[A.uid,c]],
   ["UPDATE axiora.constats SET target_insurance_number='other',version=version+1 WHERE owner_uid=$1 AND id=$2",[A.uid,c]],
   ["UPDATE axiora.official_form_parties SET insurance_number='other' WHERE owner_uid=$1 AND constat_id=$2 AND side='B'",[A.uid,c]]])await assert.rejects(business.query(sql,v),e=>e.code==='23514');
 });
 await check('V011 restores an empty copy, preserves matching rows, rejects divergence and supports the Constat FK',async()=>{
  const name='V011__repair_circumstances.sql';
  const bytes=await readFile(resolve(root,'docs/migration/sql',name));
  const sha=createHash('sha256').update(bytes).digest('hex');
  const repair=bytes.toString('utf8').replaceAll('\r\n','\n');
  const v005=await readFile(resolve(root,'docs/migration/sql/V005__reference_indexes_triggers.sql'),'utf8');
  const seed=v005.replaceAll('\r\n','\n').match(/INSERT INTO circumstances\(code,sort_order,label_fr\) VALUES\s*([\s\S]+?);/)[1];
  assert.equal(repair.match(/INSERT INTO pg_temp.axiora_v011_expected\(code,sort_order,label_fr\) VALUES\s*([\s\S]+?);/)[1],seed);
  // Only the relation name is rebound. Use a private transactional copy with the
  // live table's column types, indexes and checks, and an equivalent reference FK.
  const copy=repair.replaceAll('axiora.circumstances','pg_temp.circumstances');
  const owner=rawPool('axiora_owner',s.owner);pools.push(owner);
  const c=await owner.connect();
  try{
   await identity(op,'axiora_disposable_operator',m,true);await identity(c,'axiora_owner',m);
   await c.query('BEGIN');
   await c.query(`CREATE TEMP TABLE circumstances (LIKE axiora.circumstances INCLUDING ALL) ON COMMIT DROP;
    CREATE TEMP TABLE v011_link (circumstance_code text REFERENCES pg_temp.circumstances) ON COMMIT DROP;
    CREATE TEMP TABLE v011_ledger (LIKE axiora.schema_migrations INCLUDING ALL) ON COMMIT DROP;
    INSERT INTO pg_temp.v011_ledger SELECT * FROM axiora.schema_migrations`);
   const rows=async()=> (await c.query('SELECT * FROM pg_temp.circumstances ORDER BY sort_order')).rows;
   assert.deepEqual(await rows(),[]);
   await c.query('SAVEPOINT empty_copy');
   await c.query(copy);
   const restored=await rows();
   assert.equal(restored.length,17);
   assert.deepEqual(restored,(await op.query('SELECT * FROM axiora.circumstances ORDER BY sort_order')).rows);
   await c.query('INSERT INTO pg_temp.v011_link SELECT code FROM pg_temp.circumstances');
   await assert.rejects(c.query("INSERT INTO pg_temp.v011_link VALUES ('INVALID')"),e=>e.code==='23503');
   await c.query('ROLLBACK TO SAVEPOINT empty_copy');
   assert.deepEqual(await rows(),[]);
   await c.query('INSERT INTO pg_temp.circumstances SELECT * FROM axiora.circumstances WHERE sort_order=1');
   await c.query('SAVEPOINT partial_copy');
   await c.query(copy);
   assert.deepEqual(await rows(),restored);
   await c.query('INSERT INTO pg_temp.v011_ledger(version,filename,sha256) VALUES(11,$1,$2)',[name,sha]);
   assert.deepEqual((await c.query('SELECT version,filename,sha256 FROM pg_temp.v011_ledger ORDER BY version')).rows,
    [...history,{version:11,filename:name,sha256:sha}]);
   await c.query('ROLLBACK TO SAVEPOINT partial_copy');
   await c.query("UPDATE pg_temp.circumstances SET label_fr='DIVERGENT' WHERE sort_order=1");
   const divergent=await rows();
   await c.query('SAVEPOINT divergent_copy');
   await assert.rejects(c.query(copy),e=>e.code==='23514');
   await c.query('ROLLBACK TO SAVEPOINT divergent_copy');
   assert.deepEqual(await rows(),divergent);
   await c.query('ROLLBACK TO SAVEPOINT empty_copy');
   await c.query("INSERT INTO pg_temp.circumstances VALUES ('COLLISION',1,'Synthetic')");
   await c.query('SAVEPOINT colliding_copy');
   await assert.rejects(c.query(copy),e=>e.code==='23514');
   await c.query('ROLLBACK TO SAVEPOINT colliding_copy');
   assert.equal((await rows()).length,1);
   await c.query('ROLLBACK TO SAVEPOINT empty_copy');
   await c.query('INSERT INTO pg_temp.circumstances SELECT * FROM axiora.circumstances');
   await c.query(copy);
   assert.deepEqual(await rows(),restored);
  }finally{await c.query('ROLLBACK').finally(()=>c.release());}
 });
 await check('real Constat route persists and reloads selected circumstances',async()=>{
  const id=await draft(active),r=await header(id),codes=['PARKED','FAILED_TO_OBSERVE_PRIORITY'];
  expected(await req('PATCH',`/constats/${id}`,A,{official_form:{party_a:{circumstance_ids:codes}}},{'if-match':r.headers.etag}),200);
  const saved=(await op.query("SELECT circumstance_code FROM axiora.constat_party_circumstances WHERE owner_uid=$1 AND constat_id=$2 AND side='A'",[A.uid,id])).rows;
  assert.deepEqual(saved.map(row=>row.circumstance_code).sort(),[...codes].sort());
  assert.deepEqual((await header(id)).json().constat.official_form.party_a.circumstance_ids,codes);
 });
 await check('all pre-existing validation rows, files and V001-V007 source hashes preserved',async()=>{
  for(const [table,hashes] of baseline){const after=new Set(await rowHashes(table));assert(hashes.every(h=>after.has(h)),'pre-existing row modified in '+table);}
  for(const [p,h] of files)assert.equal(createHash('sha256').update(await readFile(p)).digest('hex'),h,'pre-existing evidence/proof changed');
  for(const e of m.sourceMigrations)assert.equal(createHash('sha256').update(await readFile(resolve(root,'docs/migration/sql',e.filename))).digest('hex'),e.sha256);
 });
 const artifact='contract-results-'+runId+'.json';
 await writeFile(resolve(home,artifact),JSON.stringify({runId,identity:m.target,systemIdentifier:m.systemIdentifier,realPostgreSQL:true,passed:checks.length,failed:0,checks,history,preservation:{tables:baseline.size,preExistingFiles:files.size,allPreserved:true},createdAt:new Date().toISOString()},null,2),{flag:'wx'});
 console.log(JSON.stringify({artifact,realPostgreSQL:true,passed:checks.length,failed:0}));
}catch(e){await writeFile(resolve(home,'contract-failure-'+runId+'.json'),JSON.stringify({runId,checks,failed:stage,code:e.code??e.name},null,2),{flag:'wx'}).catch(()=>{});console.error('FAIL '+stage+'; '+(e.code??e.name)+'; '+(e.message?.startsWith('HTTP expected')?e.message.split('\n')[0]:'assertion')+'; at '+(e.stack?.match(/contract-real\.mjs:[0-9]+:[0-9]+/)?.[0]??'unknown')+'; SQL '+JSON.stringify(lastSqlFailure && {code:lastSqlFailure.code,constraint:lastSqlFailure.constraint}));process.exitCode=1;}
finally{await app?.close();await Promise.all(pools.map(p=>p.end()));}
