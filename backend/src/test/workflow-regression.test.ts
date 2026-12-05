import test from 'node:test';
import { buildAppWithAuth } from '../app.js';
import { AuthError, type AuthService } from '../auth.js';
import assert from 'node:assert/strict';
import { createWorkflowService } from '../workflow.js';
import { ConstatError } from '../constats.js';
import type { AuthClient, AuthPool } from '../auth.js';
const points = [{x:0.1,y:0.2}];
// Local transaction model, not a PostgreSQL substitute. Enforces the V004 failure
// conditions that the previous implementation violated; SQL integration remains blocked.
class WorkflowMemory implements AuthPool {
  c: Record<string, any> = {id:'c1',status:'draft',approval_status:'none',current_revision:0,version:1,submitted_at:null};
  a: Record<string, any> = {user_uid:'a',signature:points};
  b: Record<string, any> = {user_uid:null,signature:[]};
  links: any[] = [{owner_uid:'b',contract_key:'INSURANCE-B',status:'active',role:'user',account_status:'active'}];
  independentApproval = true;
  receipts = new Map<string, any>();
  notifications: any[]=[];
  events: any[]=[];
  revisions: any[]=[];
  corrections: any[]=[];
  trace: string[]=[];
  async connect(): Promise<AuthClient> {
    const db=this;
    let backup: any;
    return {
      release() {},
      async query<T>(sql: string, v: readonly any[] = []) {
        db.trace.push(sql);
        const result=(rows: any[]=[], rowCount=rows.length) => ({rows:rows as T[],rowCount});
        if (sql==='BEGIN') { backup=structuredClone({c:db.c,a:db.a,b:db.b,receipts:db.receipts,notifications:db.notifications,events:db.events,revisions:db.revisions,corrections:db.corrections}); return result(); }
        if (sql==='ROLLBACK') { Object.assign(db,backup); return result(); }
        if (sql==='COMMIT') {
          if (db.c.status==='submitted') {
            assert.equal(db.a.confirmed_by,'a'); assert.equal(db.a.confirmed_revision,db.c.current_revision);
            assert(db.a.confirmed_at);
            assert.equal(db.b.user_uid, db.c.approval_status === 'none' ? null : 'b');
          }
          if (db.c.approval_status==='accepted') assert.equal(db.b.confirmed_revision,db.c.current_revision);
          if (db.c.approval_status==='rejected') assert(db.b.rejected_at);
          return result();
        }
        if (sql.includes('pg_advisory_xact_lock(53225, 1)')) return result();
        if (sql.includes('FROM axiora.api_idempotency')) return result(db.independentApproval ? [{id:'proof-id'}] : []);
        if (sql.includes('FROM axiora.users u') && sql.includes('AS fingerprint')) return result([{
          uid:'b', contract:'INSURANCE-B', insurer:'Test assurance', plate:'TEST', insured:'Titulaire',
          fingerprint:'test-profile', coverage_start:'2025-01-01', coverage_end:'2025-12-31'
        }]);
        if (sql.includes('SELECT *') && sql.includes('FROM axiora.constats')) {
          const visible = !db.c.discarded_at || !sql.includes("'discarded_at' IS NULL");
          const authorized = v[2] === undefined || v[2] === db.b.user_uid;
          return result(v[0] === 'a' && v[1] === 'c1' && visible && authorized ? [{...db.c}] : []);
        }
        if (sql.includes('SELECT cp.user_uid')) return result(v[2] === 'A' ? [db.a] : [{
          ...db.b,insurance_number:'insurance-b',
          association_source:db.b.target_insurance_snapshot?.source
        }]);
        if (sql.includes('SELECT ARRAY(SELECT row_to_json')) return result([{
          official_forms: [{snapshot:'preserved'}], constat_scan_links: [],
        }]);
        if (sql.includes('SELECT signature')) return result([{signature:v[2]==='A'?db.a.signature:db.b.signature}]);
        if (sql.includes('SELECT user_uid')) return result([{...(v[2]==='A'?db.a:db.b)}]);
        if (sql.includes('SELECT insurance_number,company_name')) return result([{
          insurance_number:'insurance-b', contract:'INSURANCE-B', company_name:'Test assurance',
          plate_number:'TEST', accident_date:'2026-12-04'
        }]);
        if (sql.includes('SELECT insurance_number')) return result([{insurance_number:'insurance-b'}]);
        if (sql.includes('FROM axiora.insurance_user_links')) return result(db.links);
        if (sql.includes('SELECT *, license_issue_date')) return result([{side:'A',signature:db.a.signature},{side:'B',signature:db.b.signature}]);
        if (sql.includes('SELECT side, circumstance_code') || sql.includes('SELECT name, address')) return result();
        if (sql.includes('SELECT * FROM axiora.')) return result([{snapshot:'preserved'}]);
        if (sql.includes('SELECT s.id, s.scan_type')) return result();
        if (sql.includes('SELECT decision')) return result(db.receipts.has(v[2])?[db.receipts.get(v[2])]:[]);
        if (sql.includes('INSERT INTO axiora.constat_revisions')) { db.revisions.push(v); return result([],1); }
        if (sql.includes('UPDATE axiora.official_form_parties')) {
          if(sql.includes('SET signature')) (v[2]==='A'?db.a:db.b).signature=JSON.parse(v[3]);
          if (sql.includes('owner_details = owner_details')) {
            assert(sql.includes("side = 'B'"));
            db.b.owner_details = JSON.parse(v.at(-1));
          }
          return result([],1);
        }
        if (sql.includes('DELETE FROM axiora.constat_party_circumstances')) { db.b.circumstances = []; return result([],1); }
        if (sql.includes('INSERT INTO axiora.constat_party_circumstances')) { db.b.circumstances = v[2]; return result([],1); }
        if (sql.includes('UPDATE axiora.constat_parties')) {
          if (['accepted','rejected'].includes(db.c.approval_status)) throw new Error('V004 final children immutable');
          if (sql.includes('SET driver_snapshot=$3, vehicle_snapshot=$4')) {
            assert(sql.includes("side='B'"));
            Object.assign(db.b, {driver_snapshot:JSON.parse(v[2]), vehicle_snapshot:JSON.parse(v[3]),
              insurance_snapshot:JSON.parse(v[4]), completed_by:v[5]});
          }
          else if (sql.includes('_snapshot = $3')) { const kind=['driver','vehicle','insurance'].find(k=>sql.includes(k+'_snapshot'))!; db.b[kind+'_snapshot']=JSON.parse(v[2]); }
          else if (sql.includes('SET user_uid')) { if(db.b.user_uid && db.b.user_uid!==v[2]) return result([],0); db.b.user_uid=v[2];db.b.target_insurance_snapshot=JSON.parse(v[3]); }
          else if (sql.includes("side = 'A'")) Object.assign(db.a,{confirmed_at:true,confirmed_by:'a',confirmed_revision:v[2]});
          else if (v[2]==='accepted') Object.assign(db.b,{confirmed_at:true,confirmed_by:v[3],confirmed_revision:v[4]});
          else if (v[2]==='rejected') Object.assign(db.b,{rejected_at:true,rejected_by:v[3]});
          return result([],1);
        }
        if (sql.includes('UPDATE axiora.constats')) {
          if (sql.includes("SET status = 'submitted'")) Object.assign(db.c,{status:'submitted',approval_status:v[5],submitted_at:true,current_revision:v[3],client_request_id:v[2]});
          else if (sql.includes("SET approval_status='pending'")) db.c.approval_status='pending';
          else if (sql.includes('SET approval_status')) Object.assign(db.c,{approval_status:v[2],approval_response:v[3]});
          db.c.version++; return result([{...db.c}],1);
        }
        if (sql.includes('INSERT INTO axiora.constat_response_idempotency')) { db.receipts.set(v[2],{decision:v[3],approval_response:v[4],responded_by:v[5],request_sha256:v[6]}); return result([],1); }
        if (sql.includes('INSERT INTO axiora.constat_corrections')) { db.corrections.push(v); return result([],1); }
        if (sql.includes('INSERT INTO axiora.workflow_events')) { db.events.push(v);return result([],1); }
        if (sql.includes('INSERT INTO axiora.notifications')) {
          const eventId = sql.includes("'constat_party_b_joined'") ? v[5] : v[7];
          assert(db.events.some(event=>event[0]===eventId),'notification FK requires persisted event');db.notifications.push(v); return result([],1);
        }
        throw new Error('Unmodeled query: '+sql);
      }
    };
  }
}
const status=(code:number) => (error:unknown) => error instanceof ConstatError && error.statusCode===code;
test('a discarded draft cannot be signed or submitted', async () => {
  const db = new WorkflowMemory();
  db.c.discarded_at = '2026-11-14T00:00:00Z';
  const service = createWorkflowService(db);
  await assert.rejects(service.sign('a', 'c1', 'a', 'A', points, 0), status(404));
  await assert.rejects(service.submit('a', 'c1', 'a', 'submission-key-0001'), status(404));
  assert.equal(db.c.status, 'draft');
  assert.deepEqual(db.revisions, []);
  assert.deepEqual(db.events, []);
});
async function submitted() {
 const db=new WorkflowMemory(); const service=createWorkflowService(db);
 await service.submit('a','c1','a','submission-key-0001');
 completeB(db);
 return {db,service};
}
function completeB(db: WorkflowMemory) {
 Object.assign(db.b,{completed_by:'b',has_profiles:true,initial_impact_x:0.3});
}
test('A submission confirms the new immutable revision and associates B in one transaction',async()=>{
 const {db,service}=await submitted();
 assert.equal(db.a.confirmed_revision,1);assert.equal(db.revisions.length,1);
 const snapshot=JSON.parse(db.revisions[0][3]);assert(snapshot.official_forms);assert(snapshot.constat_scan_links);
 assert.equal(db.notifications.length,2,db.trace.map(sql=>sql.trim().split('\n')[0]).join(' | '));
 await service.submit('a','c1','a','submission-key-0001');assert.equal(db.revisions.length,1);
});
test('A signature, revision conflicts, B ownership and immutable signatures',async()=>{
 const db=new WorkflowMemory();db.a.signature=[];const service=createWorkflowService(db);
 await assert.rejects(service.sign('a','c1','third','A',points,0),status(403));
 await service.sign('a','c1','a','A',points,0);
 await assert.rejects(service.sign('a','c1','a','A',points,2),status(412));
 await service.submit('a','c1','a','submission-key-0001');
 await assert.rejects(service.sign('a','c1','b','B',points,1),status(409));
 completeB(db);
 await assert.rejects(service.sign('a','c1','third','B',points,1),status(403));
 await service.sign('a','c1','b','B',points,1);
 await service.sign('a','c1','b','B',points,1); // safe retry
 await assert.rejects(service.sign('a','c1','b','B',[{x:0.4,y:0.4}],1),status(409));
});
for (const decision of ['accepted','rejected','correction'] as const) {
 test(`B ${decision}: markers precede parent transition; one receipt and notification on replay`,async()=>{
  const {db,service}=await submitted();db.b.signature=points;
  const first=await service.respond('a','c1','b',decision,'reason','response-key-0001');
  assert.deepEqual(await service.respond('a','c1','b',decision,'reason','response-key-0001'),first);
  assert.equal(db.receipts.size,1);assert.equal(db.notifications.length,3);
  assert.equal(db.corrections.length,decision==='correction'?1:0);
  await assert.rejects(service.respond('a','c1','third',decision,'reason','response-key-0001'),status(403));
  await assert.rejects(service.respond('a','c1','a',decision,'reason','response-key-0001'),status(403));
  await assert.rejects(service.respond('a','c1','b',decision,'changed','response-key-0001'),status(409));
  const changed=decision==='accepted'?'rejected':'accepted';
  await assert.rejects(service.respond('a','c1','b',changed,'reason','response-key-0001'),status(409));
 });
}
test('invalid B response never changes data; rollback keeps pending',async()=>{
 const {db,service}=await submitted();
 await assert.rejects(service.respond('a','c1','b','accepted',undefined,'response-key-0001'),status(409));
 await assert.rejects(service.respond('a','c1','b','rejected',' ','response-key-0001'),status(400));
 await assert.rejects(service.respond('a','c1','b','rejected','reason'),status(400));
 assert.equal(db.c.approval_status,'pending');assert.equal(db.receipts.size,0);assert.equal(db.notifications.length,2);
});

test('B confirms with one request, keeps civil dates and leaves signed A and evidence unchanged', async t => {
  const { db, service } = await submitted();
  const retained = structuredClone({ a: db.a, revisions: db.revisions });
  delete db.b.initial_impact_x;
  const requestKey = 'atomic-party-b-0001';
  const form = {
    driver_full_name: 'Conducteur B', license_number: 'PERMIS-B', brand: 'Marque B', plate_number: 'TEST',
    insurance_number: 'insurance-b', company_name: 'Assureur B', insurance_valid_from: '2026-02-01',
    insurance_valid_to: '2026-10-28', circumstance_ids: ['PARKED'], signature: points,
  };
  const response = { revision: 1, version: db.c.version, form, ownerName: 'Propriétaire B', policyHolderName: 'Titulaire B' };
  await assert.rejects(service.respond('a', 'c1', 'third', 'accepted', undefined, requestKey, response), status(403));
  await assert.rejects(service.respond('a', 'c1', 'b', 'accepted', undefined, requestKey, response), status(409));
  const complete = { ...response, form: { ...form, initial_impact_x: 0.4, initial_impact_y: 0.3 } };
  const stale = { ...complete, version: complete.version - 1 };
  await assert.rejects(service.respond('a', 'c1', 'b', 'accepted', undefined, requestKey, stale), status(412));
  assert.equal(db.b.signature.length, 0);
  assert.equal(db.c.approval_status, 'pending');
  const auth:AuthService={register:async()=>{},login:async()=>{throw new Error('unused');},logout:async()=>{},
    me:async()=>({uid:'b',email:'',email_normalized:'',role:'user'})};
  const readiness={query:async()=>({rows:[],rowCount:0})};
  const app=buildAppWithAuth({app:readiness,auth:readiness},auth,{write(){}},undefined,undefined,undefined,service);
  t.after(()=>app.close());
  const http = await app.inject({ method: 'POST', url: '/constats/a/c1/response',
    headers: { authorization: 'Bearer test-token' },
    payload: { decision: 'accepted', idempotencyKey: requestKey, confirmation: complete } });
  assert.equal(http.statusCode, 200, http.body);
  const result = http.json();
  assert.equal(result.approval_status, 'accepted');
  assert.deepEqual(await service.respond('a', 'c1', 'b', 'accepted', undefined, requestKey, complete), result);
  assert.equal(db.receipts.size, 1);
  assert.deepEqual(db.b.signature, points);
  assert.equal(db.b.confirmed_revision, 1);
  assert.equal(db.b.insurance_snapshot.policyHolderName, 'Titulaire B');
  assert.equal(db.b.insurance_snapshot.endDate, '2026-10-28');
  assert.equal(db.b.owner_details.name, 'Propriétaire B');
  assert.deepEqual(db.b.circumstances, ['PARKED']);
  assert.deepEqual({ a: db.a, revisions: db.revisions }, retained);
});

test('Fastify rejects unauthenticated operations and keeps owner/actor separate through real workflow service', async t=>{
 const {db,service}=await submitted();let actor='b';
 const auth:AuthService={register:async()=>{},login:async()=>{throw new Error('unused');},logout:async()=>{},
 me:async token=>{if(!token)throw new AuthError(401,'Authentication required');return {uid:actor,email:'',email_normalized:'',role:'user'};}};
 const readiness={query:async()=>({rows:[],rowCount:0})};
 const app=buildAppWithAuth({app:readiness,auth:readiness},auth,{write(){}},undefined,undefined,undefined,service);t.after(()=>app.close());
 for(const [method,url,payload] of [
 ['POST','/constats/a/c1/signature',{side:'B',points,revision:1}],
 ['PATCH','/constats/a/c1/party-data',{kind:'driver',snapshot:{fullName:'B'},revision:1,version:2}],
 ['POST','/constats/c1/submit',{idempotencyKey:'submission-key-0001'}],
 ['POST','/constats/a/c1/response',{decision:'accepted',idempotencyKey:'response-key-0001'}],
 ['GET','/constats/a/c1/party-view',undefined],['GET','/notifications',undefined],['PATCH','/notifications/n1/read',{}]
 ] as const){const r=await app.inject({method,url,payload});assert.equal(r.statusCode,401,url);}
 const headers={authorization:`Bearer ${'t'.repeat(43)}`};
 actor='third';let r=await app.inject({method:'POST',url:'/constats/a/c1/signature',headers,payload:{side:'B',points,revision:1}});assert.equal(r.statusCode,403);
 actor='b';r=await app.inject({method:'POST',url:'/constats/a/c1/signature',headers,payload:{side:'B',points,revision:1}});assert.equal(r.statusCode,200);
 r=await app.inject({method:'POST',url:'/constats/a/c1/response',headers,payload:{decision:'accepted',idempotencyKey:'response-key-0001'}});assert.equal(r.statusCode,200);
 actor='third';r=await app.inject({method:'POST',url:'/constats/a/c1/response',headers,payload:{decision:'accepted',idempotencyKey:'response-key-0001'}});assert.equal(r.statusCode,403);
 assert.equal(db.receipts.size,1);
});

test('signature retry ignores PostgreSQL JSONB object key ordering',async()=>{
 const {db,service}=await submitted();db.b.signature=[{startsStroke:true,y:0.2,x:0.1}];
 const result=await service.sign('a','c1','b','B',[{x:0.1,y:0.2,startsStroke:true}],1);
 assert.equal(result.recorded,true);
});

test('B snapshots use associated actor, reject stale writes and foreign insurance, freeze after signature',async()=>{
 const {db,service}=await submitted();
 const snapshot={fullName:'Party B',licenseNumber:'license',nationalId:null,signature:points};
 await assert.rejects(service.savePartyB('a','c1','third','driver',snapshot,1,db.c.version),status(403));
 await assert.rejects(service.savePartyB('a','c1','a','driver',snapshot,1,db.c.version),status(403));
 await assert.rejects(service.savePartyB('a','c1','b','driver',snapshot,0,db.c.version),status(412));
 const version=db.c.version;
 await service.savePartyB('a','c1','b','driver',snapshot,1,version);
 assert.deepEqual(db.b.driver_snapshot,snapshot);assert.deepEqual(db.b.signature,[]);
 await assert.rejects(service.savePartyB('a','c1','b','driver',snapshot,1,version),status(412));
 await assert.rejects(service.savePartyB('a','c1','b','insurance',{insuranceNumber:'someone-else'},1,db.c.version),status(409));
 await assert.rejects(service.savePartyB('a','c1','b','driver',{...snapshot,user_uid:'third'},1,db.c.version),status(400));
 const view=await service.getForPartyB('a','c1','b');assert.equal(view.party_b_uid,'b');
 assert.deepEqual((view.party_b_profiles as any).driver_snapshot,snapshot);
 await assert.rejects(service.getForPartyB('a','c1','third'),status(404));
 await service.sign('a','c1','b','B',points,1);
 await assert.rejects(service.savePartyB('a','c1','b','driver',snapshot,1,db.c.version),status(409));
});

test('A cannot submit a prefilled B signature and impersonate B consent',async()=>{
 const db=new WorkflowMemory();db.b.signature=points;
 await assert.rejects(createWorkflowService(db).submit('a','c1','a','submission-key-0001'),status(409));
 assert.equal(db.c.status,'draft');assert.equal(db.revisions.length,0);
});

test('no match and an unreviewed link both record A without exposing the dossier', async () => {
  for (const links of [[], [{owner_uid:'b',contract_key:'INSURANCE-B',status:'active',role:'user',account_status:'active'}]]) {
    const db = new WorkflowMemory(); db.links = links; db.independentApproval = false;
    const result = await createWorkflowService(db).submit('a','c1','a','submission-key-0001');
    assert.equal(result.approval_status, 'none');
    assert.equal(db.b.user_uid, null);
    assert.equal(db.revisions.length, 1);
    assert.equal(db.notifications.length, 0);
  }
});

test('handoff refuses ambiguous, self, disabled and inconsistent contract associations without writes',async()=>{
 for(const links of [[{owner_uid:'a',contract_key:'INSURANCE-B'}],
   [{owner_uid:'b',contract_key:'INSURANCE-B'},{owner_uid:'third',contract_key:'INSURANCE-B'}],
   [{owner_uid:'b',contract_key:'other',status:'active',role:'user',account_status:'active'}],
   [{owner_uid:'b',contract_key:'INSURANCE-B',status:'active',role:'user',account_status:'disabled'}]]){
  const db=new WorkflowMemory();db.links=links;
  await assert.rejects(createWorkflowService(db).submit('a','c1','a','submission-key-0001'),status(409));
  assert.equal(db.b.user_uid,null);assert.equal(db.revisions.length,0);assert.equal(db.notifications.length,0);
 }
 const {db}=await submitted();
 assert.deepEqual(db.b.target_insurance_snapshot,{version:1,contractNumber:'insurance-b',normalizedContractNumber:'INSURANCE-B',associatedUid:'b',source:'independently_verified_contract',verificationId:'proof-id',coverageAtAccident:'expired'});
});
