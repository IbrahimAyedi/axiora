import assert from 'node:assert/strict';
import test from 'node:test';
import { buildAppWithAuth } from '../app.js';
import { AuthError, type AuthClient, type AuthService } from '../auth.js';
import { captureProfilesSQL } from '../profile-capture.js';
import { primaryInput } from '../profile-input.js';
import { createProfileService, profileETag, profileKinds } from '../profiles.js';

const headers={authorization:`Bearer ${'t'.repeat(43)}`};
const readiness={query:async()=>({rowCount:1})};
function setup(){
  let selection:Record<string,unknown>|null=null, previous:Record<string,unknown>|null=null, denied=false, logs='', clock=0;
  const queries:Array<{sql:string;values?:readonly unknown[]}>=[];
  const records=new Map<string,Record<string,unknown>>();
  for(const owner of ['A','B'])for(const kind of profileKinds)records.set(`${owner}/${kind}/same`,{
    id:'same',owner_uid:owner,full_name:`TEST ${owner}`,plate_number:'TEST',company_name:'TEST',verification_status:'unverified',
    created_at:'2026-01-01T00:00:00.000000Z',updated_at:'2026-01-01T00:00:00.000000Z'});
  const client:AuthClient={release(){},async query<T>(sql:string,values?:readonly unknown[]){
    queries.push({sql,values});let rows:unknown[]=[];
    if(sql==='BEGIN')previous=structuredClone(selection);
    else if(sql==='ROLLBACK')selection=previous;
    else if(sql===captureProfilesSQL){
      if(selection){const row:Record<string,unknown>={...selection,links_valid:true};for(const kind of profileKinds)
        row[kind]=records.get(`${values![0]}/${kind}/${selection[`${kind}_profile_id`]}`)??null;
        rows=[row];}
    }else if(sql.startsWith('INSERT INTO axiora.user_primary_profiles')){
      const keys=sql.match(/\(owner_uid, ([^)]+)\)/)![1].split(', ');
      selection={...selection,selection_updated_at:`2026-01-01T00:00:00.${String(++clock).padStart(6,'0')}Z`};
      keys.forEach((key,i)=>{selection![key]=values![i+1];});rows=[{owner_uid:values![0]}];
    }else if(sql.includes('FOR KEY SHARE')){
      const kind=profileKinds.find(k=>sql.includes(`axiora.${k}_profiles`));
      if(records.has(`${values![0]}/${kind}/${values![1]}`))rows=[{id:values![1]}];
    }
    return {rows:rows as T[],rowCount:rows.length};
  }};
  const service=createProfileService({connect:async()=>client});
  const auth:AuthService={register:async()=>{},login:async()=>{throw Error();},logout:async()=>{},me:async()=>{
    if(denied)throw new AuthError(401,'Authentication required');return {uid:'A',role:'user',email:'',email_normalized:''};}};
  const app=buildAppWithAuth({app:readiness,auth:readiness},auth,{write(v){logs+=v;}},undefined,service);
  return {app,service,queries,records,deny:()=>{denied=true;},logs:()=>logs,selection:()=>selection};
}
test('primary DTO: omission preserves and null explicitly deselects',()=>{
  assert.deepEqual(primaryInput({driver:'same',insurance:null}),{driver_profile_id:'same',insurance_profile_id:null});
});
for(const payload of [{},{owner_uid:'B'},{userId:'B'},{isPrimary:true},{selectionUpdatedAt:'forged'},
  {driver:{id:'same'}},{driver:''},{vehicle:' '},{insurance:123},{driver_profile_id:'same'},{driver:'id\n'}])
  test(`invalid primary DTO ${Object.keys(payload).join('/')||'empty'}`,()=>{
    assert.throws(()=>primaryInput(payload),e=>(e as any).statusCode===400);
  });
test('missing row, partial/full selection and deselection; only selection table changes',async t=>{
  const f=setup();t.after(()=>f.app.close());let current=await f.service.primary('A');
  assert.equal(current.selectionUpdatedAt,null);
  current=await f.service.patchPrimary('A',{driver:'same'},profileETag(current));
  assert.equal((current.primary as any).driver.profile.isPrimary,true);
  current=await f.service.patchPrimary('A',{vehicle:'same',insurance:'same'},profileETag(current));
  assert.equal((current.primary as any).driver.id,'same');
  current=await f.service.patchPrimary('A',{vehicle:null},profileETag(current));
  assert.deepEqual((current.primary as any).vehicle,{id:null,profile:null});assert.equal((current.primary as any).insurance.id,'same');
  assert.ok(f.queries.every(q=>!/^\s*(?:UPDATE|DELETE|INSERT INTO axiora\.(?!user_primary_profiles))/.test(q.sql)));
  const lock=f.queries.find(q=>q.sql.includes('pg_advisory_xact_lock'))!;assert.deepEqual(lock.values,['A']);
  assert.ok(f.queries.filter(q=>q.sql.includes('FOR KEY SHARE')).every(q=>q.values![0]==='A'));
});
test('null on absent row and same-value PATCH renew metadata/ETag without inventing a profile',async t=>{
  const f=setup();t.after(()=>f.app.close());const absent=await f.service.primary('A');
  const first=await f.service.patchPrimary('A',{driver:null},profileETag(absent));
  assert.notEqual(profileETag(first),profileETag(absent));
  const second=await f.service.patchPrimary('A',{driver:null},profileETag(first));
  assert.notEqual(profileETag(first),profileETag(second));assert.deepEqual(first.primary,second.primary);
});
for(const [header,status] of [[undefined,428],['"stale"',412],['W/"tag"',412],['*',400],['bad',400]] as const)
  test(`primary precondition ${String(header)}: ${status}, rollback without first row creation`,async t=>{
    const f=setup();t.after(()=>f.app.close());
    await assert.rejects(f.service.patchPrimary('A',{driver:'same'},header),e=>(e as any).statusCode===status);
    assert.equal(f.selection(),null);assert.equal(f.queries.at(-1)!.sql,'ROLLBACK');
  });
test('foreign/absent profile references fail uniformly; collisions resolve to session owner',async t=>{
  const f=setup();t.after(()=>f.app.close());const current=await f.service.primary('A');
  f.records.set('B/driver/foreign',{id:'foreign',owner_uid:'B'});
  for(const id of ['foreign','missing'])await assert.rejects(f.service.patchPrimary('A',{driver:id},profileETag(current)),e=>(e as any).statusCode===409);
  const selected=await f.service.patchPrimary('A',{driver:'same'},profileETag(current));assert.equal((selected.primary as any).driver.profile.userId,'A');
});
test('HTTP selection, exact response ETag, closed DTO and no logged identifiers',async t=>{
  const f=setup();t.after(()=>f.app.close());const get=await f.app.inject({url:'/profiles/primary',headers});
  const r=await f.app.inject({method:'PATCH',url:'/profiles/primary',headers:{...headers,'if-match':get.headers.etag},payload:{driver:'same'}});
  assert.equal(r.statusCode,200);assert.equal(r.headers.etag,profileETag(r.json()));assert.equal(r.headers['cache-control'],'no-store');
  assert.equal(r.json().primary.driver.profile.isPrimary,true);assert.ok(r.json().selectionUpdatedAt);
  for(const payload of [{owner_uid:'B'},{driver:'same',verificationStatus:'confirmed'},{selectionUpdatedAt:'forged'},{}])
    assert.equal((await f.app.inject({method:'PATCH',url:'/profiles/primary',headers,payload})).statusCode,400);
  assert.ok(!f.logs().includes('TEST A'));assert.ok(!f.logs().includes(headers.authorization));
});
for(const state of ['missing','expired','revoked'])test(`primary PATCH ${state} session rejected before SQL`,async t=>{
  const f=setup();t.after(()=>f.app.close());if(state!=='missing')f.deny();
  const r=await f.app.inject({method:'PATCH',url:'/profiles/primary',headers:state==='missing'?{}:headers,payload:{driver:null}});
  assert.equal(r.statusCode,401);assert.equal(f.queries.length,0);
});
