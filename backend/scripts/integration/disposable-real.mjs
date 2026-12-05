import assert from 'node:assert/strict';
import { randomUUID, randomBytes, createHash } from 'node:crypto';
import { readFile, writeFile, readdir, mkdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { load,secrets,rawPool,guarded,identity,home,root,lastSqlFailure } from './disposable-safety.mjs';
import { buildAppWithAuth } from '../../dist/app.js';
import { createAuthService } from '../../dist/auth.js';
import { createConstatService } from '../../dist/constats.js';
import { createProfileService } from '../../dist/profiles.js';
import { createEvidenceService,publishEvidenceBytes } from '../../dist/evidence.js';
import { createWorkflowService } from '../../dist/workflow.js';
assert.deepEqual(process.argv.slice(2),['--execute-disposable-real']);
const runId=randomUUID(), results=[], pools=[];let app;let stage='identity';
try {
 const m=await load(), secret=await secrets();
 const op=rawPool('axiora_disposable_operator',secret.operator);pools.push(op);
 await identity(op,'axiora_disposable_operator',m,true);
 const make=(role,key)=>{const p=rawPool(role,secret[key]);pools.push(p);return guarded(p,role,m,op);};
 const business=make('axiora_app','app'),authPool=make('axiora_auth','auth');
 const operator=guarded(op,'axiora_disposable_operator',m);
 const evidenceRoot=resolve(home,'evidence',runId);await mkdir(evidenceRoot,{recursive:true});
 app=buildAppWithAuth({app:business,auth:authPool},createAuthService(authPool),{write(){}},
   createConstatService(business),createProfileService(business),createEvidenceService(business,evidenceRoot),createWorkflowService(business));
 async function check(name,fn){stage=name;await fn();results.push({name,status:'PASS'});console.log('PASS '+name);}
 async function req(method,url,token,payload,extra={}){
  return app.inject({method,url,headers:{...(token?{authorization:'Bearer '+token}:{}),...extra},...(payload===undefined?{}:{payload})});
 }
 function expect(r,status){assert.equal(r.statusCode,status,`HTTP expected ${status}, actual ${r.statusCode}`);return r;}
 const accounts=[];const password=randomBytes(32).toString('hex');
 await check('real Auth register/login A B third; no real accounts',async()=>{
  for(const side of ['a','b','third']){
   const email=`${side}-${runId}@axiora.invalid`;
   expect(await req('POST','/auth/register',null,{email,password}),202);
   const login=expect(await req('POST','/auth/login',null,{email,password}),200).json();
   accounts.push({uid:login.user.uid,token:login.token});
   expect(await req('GET','/auth/me',login.token),200);
  }
 });
 const [A,B,T]=accounts;
 const insurance='synthetic-'+runId;
 await operator.query("INSERT INTO axiora.insurance_user_links(normalized_number,original_number,owner_uid,status) VALUES($1,$1,$2,'active')",[insurance,B.uid]);
 await check('real ACL app/auth deny secrets, role changes and unauthorized business access',async()=>{
  for(const [pool,sql] of [[authPool,'SELECT * FROM axiora.constats'],[authPool,'SELECT * FROM axiora.constat_response_idempotency'],
   [business,'SELECT * FROM axiora.auth_credentials'],[business,"UPDATE axiora.users SET role='admin'"],
   [business,'DELETE FROM axiora.constats']])await assert.rejects(pool.query(sql),e=>e.code==='42501');
  const roles=(await operator.query("SELECT rolname,rolsuper,rolcreatedb,rolcreaterole,rolbypassrls FROM pg_roles WHERE rolname IN ('axiora_app','axiora_auth')")).rows;
  assert.equal(roles.length,2);assert(roles.every(r=>!r.rolsuper&&!r.rolcreatedb&&!r.rolcreaterole&&!r.rolbypassrls));
 });
 const points=[{x:0.2,y:0.3,startsStroke:true},{x:0.4,y:0.5}];
 const bytes=Buffer.from([137,80,78,71,13,10,26,10]);
 const upload=(scanId,position=0,body=bytes)=>({scanId,position,purpose:'photo',scanType:'vehicle_photo',contentType:'image/png',base64:body.toString('base64')});
 const evidencePath=(id,scan)=>resolve(evidenceRoot,A.uid,id,scan+'.bin');
 async function draft(){const r=expect(await req('POST','/constats',A.token,{official_form:{party_b:{insurance_number:insurance}}}),201);return r.json().constat.id;}
 async function signA(id,revision=0){return expect(await req('POST',`/constats/${id}/signature`,A.token,{side:'A',points,revision}),200);}
 async function submit(id){await signA(id);return expect(await req('POST',`/constats/${id}/submit`,A.token,{idempotencyKey:randomUUID()}),200);}
 async function signB(id,revision=1){return expect(await req('POST',`/constats/${A.uid}/${id}/signature`,B.token,{side:'B',points,revision}),200);}
 async function respond(id,decision,key=randomUUID(),reason='synthetic reason',actor=B){return req('POST',`/constats/${A.uid}/${id}/response`,actor.token,{decision,reason,idempotencyKey:key});}
 const id=await draft();
 await check('Fastify Auth and owner A B third isolation',async()=>{
  expect(await req('GET',`/constats/${id}`,null),401);expect(await req('GET',`/constats/${id}`,B.token),404);
  expect(await req('POST',`/constats/${id}/evidence`,null,upload(randomUUID())),401);
  expect(await req('POST',`/constats/${id}/signature`,T.token,{side:'A',points,revision:0}),404);
  expect(await req('GET',`/constats/${A.uid}/${id}/party-view`,T.token),404);
 });
 await check('ETag real concurrent updates serialize: one success, one stale rejection',async()=>{
  const r=expect(await req('GET',`/constats/${id}`,A.token),200);const etag=r.headers.etag;
  const responses=await Promise.all(['one','two'].map(notes=>req('PATCH',`/constats/${id}`,A.token,{notes},{'if-match':etag})));
  assert.deepEqual(responses.map(r=>r.statusCode).sort(),[200,412]);
  expect(await req('PATCH',`/constats/${id}`,A.token,{notes:'stale'},{'if-match':etag}),412);
 });
 const scan=randomUUID();
 await check('Evidence concurrent absent scanId: identical uploads converge, bytes intact',async()=>{
  const responses=await Promise.all(Array.from({length:4},()=>req('POST',`/constats/${id}/evidence`,A.token,upload(scan))));
  assert(responses.every(r=>r.statusCode===201));
  assert.deepEqual(await readFile(evidencePath(id,scan)),bytes);
  assert.equal(Number((await operator.query('SELECT count(*) FROM axiora.constat_scan_links WHERE owner_uid=$1 AND constat_id=$2 AND scan_id=$3',[A.uid,id,scan])).rows[0].count),1);
  expect(await req('POST',`/constats/${id}/evidence`,A.token,upload(scan,0,Buffer.concat([bytes,Buffer.from([1])]))),409);
  expect(await req('GET',`/constats/${id}/evidence/${scan}`,A.token),200);
 });
 await check('Evidence concurrent different bytes preserve exactly one winner',async()=>{
  const conflict=randomUUID(),different=Buffer.concat([bytes,Buffer.from([1])]);
  const replies=await Promise.all([req('POST',`/constats/${id}/evidence`,A.token,upload(conflict,3)),req('POST',`/constats/${id}/evidence`,A.token,upload(conflict,3,different))]);
  assert.deepEqual(replies.map(r=>r.statusCode).sort(),[201,409]);
  const stored=await readFile(evidencePath(id,conflict));assert(stored.equals(bytes)||stored.equals(different));
 });
 await check('Evidence unavailable storage never commits ready metadata',async()=>{
  const blocked=resolve(evidenceRoot,'storage-unavailable');await writeFile(blocked,'synthetic blocked storage',{flag:'wx'});
  const separate=buildAppWithAuth({app:business,auth:authPool},createAuthService(authPool),{write(){}},undefined,undefined,createEvidenceService(business,blocked));
  const scanId=randomUUID();
  try{expect(await separate.inject({method:'POST',url:`/constats/${id}/evidence`,headers:{authorization:'Bearer '+A.token},payload:upload(scanId,4)}),500);}finally{await separate.close();}
  assert.equal(Number((await operator.query('SELECT count(*) FROM axiora.document_scans WHERE owner_uid=$1 AND id=$2',[A.uid,scanId])).rows[0].count),0);
 });
 await check('Evidence SQL rollback preserves winner file and retry adopts orphan',async()=>{
  const other=randomUUID();expect(await req('POST',`/constats/${id}/evidence`,A.token,upload(other)),500); // occupied purpose/position
  assert.equal(Number((await operator.query('SELECT count(*) FROM axiora.document_scans WHERE owner_uid=$1 AND id=$2',[A.uid,other])).rows[0].count),0);
  assert.deepEqual(await readFile(evidencePath(id,scan)),bytes);assert.deepEqual(await readFile(evidencePath(id,other)),bytes);
  expect(await req('POST',`/constats/${id}/evidence`,A.token,upload(other,1)),201);
  assert.deepEqual(await readFile(evidencePath(id,other)),bytes);
 });
 await check('Evidence process interruption before registration recovers with real PostgreSQL',async()=>{
  const orphan=randomUUID(),file=evidencePath(id,orphan);
  const mod=new URL('../../dist/evidence.js',import.meta.url).href;
  const child=spawnSync(process.execPath,['--input-type=module','-e',`import {publishEvidenceBytes} from ${JSON.stringify(mod)};await publishEvidenceBytes(process.argv[1],Buffer.from(process.argv[2],'base64'));process.exit(73);`,file,bytes.toString('base64')],{windowsHide:true,encoding:'utf8',timeout:15000});
  assert.equal(child.status,73);expect(await req('POST',`/constats/${id}/evidence`,A.token,upload(orphan,2)),201);
  assert.deepEqual(await readFile(file),bytes);
 });
 await check('A signature, transaction submission, A confirmation and secure B association',async()=>{
  await signA(id);
  const signed=expect(await req('GET',`/constats/${id}`,A.token),200);
  expect(await req('PATCH',`/constats/${id}`,A.token,{notes:'new reviewed content'},{'if-match':signed.headers.etag}),200);
  expect(await req('POST',`/constats/${id}/submit`,A.token,{idempotencyKey:randomUUID()}),409);
  await submit(id);
  const parties=(await operator.query('SELECT side,user_uid,confirmed_by,confirmed_revision FROM axiora.constat_parties WHERE owner_uid=$1 AND constat_id=$2 ORDER BY side',[A.uid,id])).rows;
  assert.equal(parties[0].confirmed_by,A.uid);assert.equal(parties[0].confirmed_revision,1);assert.equal(parties[1].user_uid,B.uid);
  expect(await req('GET',`/constats/${A.uid}/${id}/party-view`,B.token),200);
  expect(await req('GET',`/constats/${A.uid}/${id}/party-view`,T.token),404);
  expect(await req('POST',`/constats/${A.uid}/${id}/signature`,T.token,{side:'B',points,revision:1}),403);
  expect(await req('POST',`/constats/${A.uid}/${id}/signature`,B.token,{side:'B',points,revision:0}),412);
 });
 await check('B data: association, optimistic version and immutable insurance identity',async()=>{
  const view=expect(await req('GET',`/constats/${A.uid}/${id}/party-view`,B.token),200).json();
  const body={kind:'driver',snapshot:{fullName:'Synthetic B',licenseNumber:'SYNTHETIC',nationalId:null,signature:points},revision:1,version:view.version};
  expect(await req('PATCH',`/constats/${A.uid}/${id}/party-data`,T.token,body),403);
  expect(await req('PATCH',`/constats/${A.uid}/${id}/party-data`,B.token,body),200);
  expect(await req('PATCH',`/constats/${A.uid}/${id}/party-data`,B.token,body),412);
  expect(await req('PATCH',`/constats/${A.uid}/${id}/party-data`,B.token,{...body,kind:'insurance',snapshot:{insuranceNumber:'other'},version:view.version+1}),409);
 });
 await check('B signature, concurrent persistent replay, changed payload and third-party rejection',async()=>{
  await signB(id);await signB(id);
  const key=randomUUID();const responses=await Promise.all(Array.from({length:4},()=>respond(id,'accepted',key)));
  assert(responses.every(r=>r.statusCode===200));
  expect(await respond(id,'accepted',key,'changed'),409);expect(await respond(id,'rejected',key),409);
  expect(await respond(id,'accepted',key,'synthetic reason',T),403);expect(await respond(id,'accepted',key,'synthetic reason',A),403);
  const receipt=(await operator.query('SELECT count(*) FROM axiora.constat_response_idempotency WHERE owner_uid=$1 AND constat_id=$2',[A.uid,id])).rows[0];assert.equal(Number(receipt.count),1);
  // New Fastify/service instances use the persisted receipt, not a process-local cache.
  const second=buildAppWithAuth({app:business,auth:authPool},createAuthService(authPool),{write(){}},undefined,undefined,undefined,createWorkflowService(business));
  try{expect(await second.inject({method:'POST',url:`/constats/${A.uid}/${id}/response`,headers:{authorization:'Bearer '+B.token},payload:{decision:'accepted',reason:'synthetic reason',idempotencyKey:key}}),200);}finally{await second.close();}
 });
 await check('Notifications scoped by recipient; revision and final children immutable',async()=>{
  const a=expect(await req('GET','/notifications',A.token),200).json().notifications;
  const b=expect(await req('GET','/notifications',B.token),200).json().notifications;
  assert.equal(a.filter(n=>n.constat_id===id).length,1);assert.equal(b.filter(n=>n.constat_id===id).length,1);
  expect(await req('PATCH',`/notifications/${a[0].id}/read`,T.token,{}),404);
  expect(await req('PATCH',`/notifications/${a[0].id}/read`,A.token,{}),200);
  await assert.rejects(business.query("UPDATE axiora.constat_revisions SET content='{}' WHERE owner_uid=$1 AND constat_id=$2",[A.uid,id]),e=>e.code==='42501'||e.code==='23514');
  await assert.rejects(business.query("UPDATE axiora.constat_parties SET completed_at=completed_at WHERE owner_uid=$1 AND constat_id=$2",[A.uid,id]),e=>e.code==='23514');
  assert.deepEqual(await readFile(evidencePath(id,scan)),bytes);
 });
 for(const decision of ['rejected','correction'])await check('B '+decision+' with real deferred invariants and replay',async()=>{
  const c=await draft();await submit(c);const key=randomUUID();expect(await respond(c,decision,key),200);expect(await respond(c,decision,key),200);
  const row=(await operator.query('SELECT approval_status FROM axiora.constats WHERE owner_uid=$1 AND id=$2',[A.uid,c])).rows[0];assert.equal(row.approval_status,decision);
  if(decision==='correction')assert.equal(Number((await operator.query('SELECT count(*) FROM axiora.constat_corrections WHERE owner_uid=$1 AND constat_id=$2 AND resolved_at IS NULL',[A.uid,c])).rows[0].count),1);
 });
 await check('Human profile confirmation and explicit recapture require ETag and invalidate A signature',async()=>{
  const c=await draft(),profileId=randomUUID();
  const created=expect(await req('PUT',`/profiles/driver/${profileId}`,A.token,{fullName:'SYNTHETIC DRIVER',licenseNumber:'SYNTHETIC'},{'if-none-match':'*'}),201);
  const primary=expect(await req('GET','/profiles/primary',A.token),200);
  expect(await req('PATCH','/profiles/primary',A.token,{driver:profileId},{'if-match':primary.headers.etag}),200);
  await signA(c);
  const before=expect(await req('GET',`/constats/${c}`,A.token),200);
  expect(await req('POST',`/constats/${c}/recapture`,A.token,{kind:'driver'},{'if-match':before.headers.etag}),409);
  expect(await req('POST',`/profiles/driver/${profileId}/confirm`,T.token,{}, {'if-match':created.headers.etag}),404);
  const latest=expect(await req('GET',`/profiles/driver/${profileId}`,A.token),200);
  const confirmed=expect(await req('POST',`/profiles/driver/${profileId}/confirm`,A.token,{scanId:randomUUID()},{'if-match':latest.headers.etag}),200);
  assert.equal(confirmed.json().profile.verificationStatus,'confirmed');
  const captured=expect(await req('POST',`/constats/${c}/recapture`,A.token,{kind:'driver'},{'if-match':before.headers.etag}),200);
  assert.equal(captured.json().constat.party_a_profiles.driver_snapshot.fullName,'SYNTHETIC DRIVER');
  assert.deepEqual(captured.json().constat.official_form.party_a.signature,[]);
  expect(await req('POST',`/constats/${c}/recapture`,A.token,{kind:'driver'},{'if-match':before.headers.etag}),412);
  const changed=expect(await req('PATCH',`/profiles/driver/${profileId}`,A.token,{fullName:'SYNTHETIC EDIT'},{'if-match':confirmed.headers.etag}),200);
  assert.equal(changed.json().profile.verificationStatus,'unverified');
  expect(await req('POST',`/constats/${c}/recapture`,A.token,{kind:'driver'},{'if-match':captured.headers.etag}),409);
  assert.equal((await req('GET',`/constats/${c}`,A.token)).json().constat.party_a_profiles.driver_snapshot.fullName,'SYNTHETIC DRIVER');
 });
 await check('A correction edit re-sign resubmit revision, history, replay and renewed B consent',async()=>{
  const c=await draft();await submit(c);await signB(c);expect(await respond(c,'correction'),200);
  let before=expect(await req('GET',`/constats/${c}`,A.token),200);const current=before.json().constat;
  const correctionScan=randomUUID();
  expect(await req('POST',`/constats/${c}/evidence`,A.token,upload(correctionScan)),409);
  expect(await req('POST',`/constats/${c}/evidence`,A.token,{...upload(correctionScan),correctionRequestId:randomUUID()}),409);
  expect(await req('POST',`/constats/${c}/evidence`,A.token,{...upload(correctionScan),correctionRequestId:current.corrections[0].id}),201);
  before=expect(await req('GET',`/constats/${c}`,A.token),200);
  const revisionHash=(await operator.query('SELECT content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2 AND revision=1',[A.uid,c])).rows[0].content_sha256;
  const primary=expect(await req('GET','/profiles/primary',A.token),200).json().primary.driver;
  const profile=expect(await req('GET',`/profiles/driver/${primary.id}`,A.token),200);
  const confirmed=expect(await req('POST',`/profiles/driver/${primary.id}/confirm`,A.token,{}, {'if-match':profile.headers.etag}),200).json().profile;
  const body={requestId:current.corrections[0].id,baseRevision:1,idempotencyKey:randomUUID(),signature:points,recapture:[{kind:'driver',id:primary.id,updatedAt:confirmed.updatedAt}],payload:{notes:'Synthetic corrected content',official_form:{party_a:{driver_full_name:'SYNTHETIC CORRECTED A'}}}};
  const path=`/constats/${c}/correction-resubmit`;
  expect(await req('POST',path,T.token,body,{'if-match':before.headers.etag}),404);
  expect(await req('POST',path,A.token,{...body,baseRevision:0},{'if-match':before.headers.etag}),400);
  expect(await req('POST',path,A.token,body,{'if-match':'"stale"'}),412);
  const after=expect(await req('POST',path,A.token,body,{'if-match':before.headers.etag}),200).json().constat;
  const priorConsent=(await operator.query("SELECT metadata FROM axiora.workflow_events WHERE owner_uid=$1 AND constat_id=$2 AND event_type='constat_response' ORDER BY aggregate_version LIMIT 1",[A.uid,c])).rows[0];assert.deepEqual(priorConsent.metadata.partyBSignature,points);
  assert.equal(after.current_revision,2);assert.equal(after.party_a_profiles.driver_snapshot.fullName,'SYNTHETIC EDIT');assert.equal(after.approval_status,'pending');assert.equal(after.corrections[0].resolved_revision,2);
  assert.deepEqual(after.official_form.party_b.signature,[]);
  expect(await req('POST',path,A.token,body,{'if-match':before.headers.etag}),200);
  expect(await req('POST',path,A.token,{...body,payload:{notes:'different'}},{'if-match':before.headers.etag}),409);
  assert.equal((await operator.query('SELECT content_sha256 FROM axiora.constat_revisions WHERE owner_uid=$1 AND constat_id=$2 AND revision=1',[A.uid,c])).rows[0].content_sha256,revisionHash);
  const a=(await operator.query("SELECT confirmed_revision FROM axiora.constat_parties WHERE owner_uid=$1 AND constat_id=$2 AND side='A'",[A.uid,c])).rows[0];assert.equal(a.confirmed_revision,2);
  expect(await req('POST',`/constats/${A.uid}/${c}/signature`,B.token,{side:'B',points,revision:1}),412);
  assert.deepEqual(await readFile(evidencePath(c,correctionScan)),bytes);
  await signB(c,2);expect(await respond(c,'accepted'),200);
  const notifications=(await operator.query('SELECT count(*) FROM axiora.notifications WHERE recipient_uid=$1 AND constat_id=$2',[B.uid,c])).rows[0];assert.equal(Number(notifications.count),2);
 });
 await check('Failed notification rolls back Fastify response, markers and idempotency together',async()=>{
  const c=await draft();await submit(c);await signB(c);
  const name='fault_'+runId.replaceAll('-','');
  await operator.query(`CREATE FUNCTION axiora_it.${name}() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN IF NEW.constat_id = '${c}' THEN RAISE EXCEPTION 'synthetic injected notification failure'; END IF; RETURN NEW; END $$;
    REVOKE ALL ON FUNCTION axiora_it.${name}() FROM PUBLIC;
    CREATE TRIGGER ${name} BEFORE INSERT ON axiora.notifications FOR EACH ROW EXECUTE FUNCTION axiora_it.${name}()`);
  expect(await respond(c,'accepted'),500);
  const row=(await operator.query("SELECT c.approval_status,p.confirmed_at FROM axiora.constats c JOIN axiora.constat_parties p ON (p.owner_uid,p.constat_id)=(c.owner_uid,c.id) AND p.side='B' WHERE c.owner_uid=$1 AND c.id=$2",[A.uid,c])).rows[0];
  assert.equal(row.approval_status,'pending');assert.equal(row.confirmed_at,null);
  assert.equal(Number((await operator.query('SELECT count(*) FROM axiora.workflow_events WHERE owner_uid=$1 AND constat_id=$2',[A.uid,c])).rows[0].count),1);
  assert.equal(Number((await operator.query('SELECT count(*) FROM axiora.constat_response_idempotency WHERE owner_uid=$1 AND constat_id=$2',[A.uid,c])).rows[0].count),0);
 });
 await check('V008 constraints foreign keys and append-only ACL are enforced by PostgreSQL',async()=>{
  const owner=make('axiora_owner','owner');
  for(const [key,decision,response,actor,sha] of [['short','accepted','accepted',B.uid,'a'.repeat(64)],
   [randomUUID(),'correction','accepted',B.uid,'a'.repeat(64)],[randomUUID(),'accepted','accepted','missing-user','a'.repeat(64)],
   [randomUUID(),'accepted','accepted',B.uid,'bad']]) {
   await assert.rejects(owner.query(`INSERT INTO axiora.constat_response_idempotency(owner_uid,constat_id,idempotency_key,decision,approval_response,responded_by,request_sha256) VALUES($1,$2,$3,$4,$5,$6,$7)`,[A.uid,id,key,decision,response,actor,sha]),e=>['23514','23503'].includes(e.code));
  }
  await assert.rejects(business.query('UPDATE axiora.constat_response_idempotency SET decision=decision'),e=>e.code==='42501');
  await assert.rejects(owner.query('UPDATE axiora.constat_response_idempotency SET decision=decision'),e=>e.code==='23514');
 });
 await check('Evidence temporaries cleaned, metadata and every committed ready file agree',async()=>{
  const rows=(await operator.query(`SELECT l.constat_id,l.scan_id,f.sha256,f.byte_length FROM axiora.constat_scan_links l JOIN axiora.document_scans s ON (s.owner_uid,s.id)=(l.owner_uid,l.scan_id) JOIN axiora.evidence_files f ON (f.owner_uid,f.id)=(s.owner_uid,s.file_id) WHERE l.owner_uid=$1 AND f.state='ready'`,[A.uid])).rows;
  assert(rows.length>=3);for(const r of rows){const content=await readFile(evidencePath(r.constat_id,r.scan_id));assert.equal(createHash('sha256').update(content).digest('hex'),r.sha256);assert.equal(content.length,Number(r.byte_length));}
  assert(!(await readdir(evidenceRoot,{recursive:true})).some(p=>p.endsWith('.tmp')));
 });
 await writeFile(resolve(home,'sql-results-'+runId+'.json'),JSON.stringify({runId,identity:m.target,systemIdentifier:m.systemIdentifier,realPostgreSQL:true,passed:results.length,failed:0,results,evidenceRoot,createdAt:new Date().toISOString()},null,2));
 console.log(JSON.stringify({realPostgreSQL:true,passed:results.length,failed:0,runId}));
}catch(e){results.push({name:stage,status:'FAIL',code:e.code??e.name});await writeFile(resolve(home,'sql-failure-'+runId+'.json'),JSON.stringify({runId,results},null,2)).catch(()=>{});console.error('FAIL '+stage+'; '+(e.code??e.name)+'; '+(e.message?.startsWith('HTTP expected')?e.message.split('\n')[0]:'assertion')+'; SQL '+JSON.stringify(lastSqlFailure));process.exitCode=1;}
finally{await app?.close();await Promise.all(pools.map(p=>p.end()));}
