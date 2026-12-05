import assert from 'node:assert/strict';
import test from 'node:test';
import { buildAppWithAuth } from '../app.js';
import { AuthError, type AuthService } from '../auth.js';
import { profileInput, requireProfileCreation, requireProfileMatch } from '../profile-input.js';
import { createProfileService, profileETag, type ProfileKind, type ProfileService } from '../profiles.js';

const headers = { authorization: `Bearer ${'t'.repeat(43)}` };
const ready = { query: async () => ({ rowCount: 1 }) };
const invalid = (fn: () => unknown, status = 400) => assert.throws(fn, e => (e as {statusCode:number}).statusCode === status);

for (const [kind, payload] of [ ['driver', {fullName:''}], ['vehicle',{plateNumber:''}], ['insurance',{companyName:''}] ] as const) {
  test(`${kind} creation uses Dart required strings, preserves blanks and rejects missing required field`, () => {
    assert.ok(Object.values(profileInput(kind,payload,true)).includes(''));
    invalid(() => profileInput(kind,{},true));
    const key = Object.keys(payload)[0]; invalid(() => profileInput(kind,{[key]:null},true));
  });
}
test('insurance optional number defaults remain compatible; aliases normalize to one SQL column', () => {
  assert.deepEqual(profileInput('insurance',{companyName:''},true),{company_name:''});
  assert.deepEqual(profileInput('insurance',{insuranceNumber:'TEST',contractNumber:'TEST',policyHolderName:null,insuredFullName:null,policyType:''},false),
    {contract_number:'TEST',insured_full_name:null,contract_type:''});
  for (const pair of [['contractNumber','insuranceNumber'],['insuredFullName','policyHolderName'],['contractType','policyType']])
    invalid(() => profileInput('insurance',{[pair[0]]:'TEST',[pair[1]]:null},false));
});
test('civil dates accept calendar/local midnight and UTC midnight without offset conversion', () => {
  for (const date of ['2000-02-29','2000-02-29T00:00:00.000','2000-02-29T00:00:00.000000Z'])
    assert.deepEqual(profileInput('driver',{dateOfBirth:date},false),{date_of_birth:'2000-02-29'});
  for (const date of ['2001-02-29','2026-04-31','0000-01-01','2026-01-01T12:00:00Z','2026-01-01T00:00:00+01:00',''])
    invalid(() => profileInput('driver',{dateOfBirth:date},false));
});
test('PATCH distinguishes omitted, null and empty; references cannot be blank', () => {
  assert.deepEqual(profileInput('driver',{address:null,licenseNumber:''},false),{address:null,license_number:''});
  assert.deepEqual(profileInput('vehicle',{insuranceProfileId:null},false),{insurance_profile_id:null});
  invalid(() => profileInput('driver',{},false));
  invalid(() => profileInput('driver',{driverDocumentScanId:' '},false));
  invalid(() => profileInput('driver',{fullName:'A\0B'},false));
});
for (const field of ['owner_uid','userId','id','isPrimary','verificationStatus','createdAt','updatedAt','raw_ocr','official_form','is_auto_filled']) {
  test(`technical field ${field} cannot be written`, () => {
    for (const create of [true,false]) invalid(() => profileInput('driver',{fullName:'TEST',[field]:'forged'},create));
  });
}
test('creation precondition and PATCH concrete strong ETag semantics', () => {
  invalid(() => requireProfileCreation(undefined),428); invalid(() => requireProfileCreation('"tag"'));
  requireProfileCreation(' * ');
  invalid(() => requireProfileMatch(undefined,'"tag"'),428);
  for (const header of ['*','"a", "b"','bad','']) invalid(() => requireProfileMatch(header,'"tag"'));
  for (const header of ['W/"tag"','"old"']) invalid(() => requireProfileMatch(header,'"tag"'),412);
  requireProfileMatch(' "tag" ','"tag"');
});
function httpFixture() {
  let denied = false, logs = '', calls = 0;
  const auth: AuthService = {register:async()=>{},login:async()=>{throw Error();},logout:async()=>{},
    me:async()=>{if(denied)throw new AuthError(401,'Authentication required');return {uid:'SESSION_OWNER',role:'user',email:'',email_normalized:''};}};
  const service: ProfileService = {
    confirm: async () => ({}),get:async()=>({}),primary:async()=>({}),
    patchPrimary:async()=>({}),
    create:async(owner,kind,id,payload,header)=>{calls++;assert.equal(owner,'SESSION_OWNER');requireProfileCreation(header);
      profileInput(kind,payload,true);return {profile:{id,userId:owner,...payload}};},
    patch:async(owner,kind,id,payload,header)=>{calls++;assert.equal(owner,'SESSION_OWNER');requireProfileMatch(header,'"valid"');
      profileInput(kind,payload,false);return {profile:{id,userId:owner,...payload}};}};
  const app=buildAppWithAuth({app:ready,auth:ready},auth,{write(v){logs+=v;}},undefined,service);
  return {app,deny:()=>{denied=true;},logs:()=>logs,calls:()=>calls};
}
test('HTTP conditional PUT/PATCH route uses session and sends exact JSON ETag without logging payload',async t=>{
  const f=httpFixture();t.after(()=>f.app.close());
  for(const [method,condition] of [['PUT',{'if-none-match':'*'}],['PATCH',{'if-match':'"valid"'}]] as const){
    const r=await f.app.inject({method,url:'/profiles/driver/PRIVATE_ID',headers:{...headers,...condition},payload:{fullName:'PRIVATE_NAME'}});
    assert.equal(r.statusCode,method==='PUT'?201:200);assert.equal(r.headers.etag,profileETag(r.json()));
    assert.equal(r.headers['cache-control'],'no-store');assert.equal(r.json().profile.userId,'SESSION_OWNER');
    if(method==='PUT')assert.equal(r.headers.location,'/profiles/driver/PRIVATE_ID');
  }
  assert.ok(!f.logs().includes('PRIVATE_NAME'));assert.ok(!f.logs().includes('PRIVATE_ID'));
});
test('write routes require valid session before SQL/service, including revoked session',async t=>{
  const f=httpFixture();t.after(()=>f.app.close());
  for(const method of ['PUT','PATCH'] as const){
    assert.equal((await f.app.inject({method,url:'/profiles/driver/id',payload:{fullName:'TEST'}})).statusCode,401);
    f.deny();assert.equal((await f.app.inject({method,url:'/profiles/driver/id',headers,payload:{fullName:'TEST'}})).statusCode,401);
  }
  assert.equal(f.calls(),0);
});
test('HTTP rejects technical fields, wrong kind fields, invalid kind and owner query',async t=>{
  const f=httpFixture();t.after(()=>f.app.close());
  for(const [url,payload] of [
    ['/profiles/driver/id',{fullName:'TEST',userId:'foreign'}],['/profiles/driver/id',{companyName:'wrong kind'}],
    ['/profiles/other/id',{fullName:'TEST'}],
    ['/profiles/driver/id?owner_uid=foreign',{fullName:'TEST'}]
  ] as const){
    assert.equal((await f.app.inject({method:'PUT',url,headers:{...headers,'if-none-match':'*'},payload})).statusCode,400);
  }
});
test('service rejects malformed identity and payload before checking out SQL connection',async()=>{
  let connects=0;const service=createProfileService({connect:async()=>{connects++;throw Error();}});
  for(const id of ['',' ', 'id\n', 'x'.repeat(1025)])await assert.rejects(service.create('A','driver',id,{fullName:''},'*'),e=>(e as any).statusCode===400);
  await assert.rejects(service.patch('A','bad' as ProfileKind,'id',{fullName:''},'"tag"'),e=>(e as any).statusCode===400);
  await assert.rejects(service.create('A','driver','id',{fullName:'',createdAt:'forged'},'*'),e=>(e as any).statusCode===400);
  assert.equal(connects,0);
});
test('SQL failure rolls back and releases; rollback failure discards connection without private details',async()=>{
  for(const failRollback of [false,true]){
    const queries:string[]=[];let broken:Error|undefined, released=false;
    const service=createProfileService({connect:async()=>({release(error){released=true;broken=error;},async query<T>(sql:string){
      queries.push(sql);if(sql==='BEGIN')return {rows:[] as T[],rowCount:0};
      if(sql==='ROLLBACK'&&!failRollback)return {rows:[] as T[],rowCount:0};throw Error('PRIVATE_SQL_DATA');
    }})});
    await assert.rejects(service.patch('A','driver','id',{fullName:'TEST'},'"tag"'),e=>(e as any).statusCode===500&&(e as Error).message==='Profiles unavailable');
    assert.equal(queries.at(-1),'ROLLBACK');assert.equal(released,true);assert.equal(Boolean(broken),failRollback);
  }
});
