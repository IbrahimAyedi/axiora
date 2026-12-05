// Only local emulator accounts; never imports production provisioning utilities.
const assert=require('node:assert/strict');
const {createRequire}=require('node:module');
const {resolve}=require('node:path');
const {writeFileSync}=require('node:fs');
const sdk=createRequire(resolve(__dirname,'../functions/package.json'));
const {initializeApp,deleteApp}=sdk('firebase-admin/app');
const {getAuth}=sdk('firebase-admin/auth');
const {getFirestore}=sdk('firebase-admin/firestore');
const project='demo-axiora-01';
async function local(url,options={}) {
 const u=new URL(url);assert.equal(u.hostname,'127.0.0.1');
 assert.ok(['9099','8085','5001','9199','5050','5051'].includes(u.port));
 return fetch(u,{...options,signal:AbortSignal.timeout(30000)});
}
async function main(){
 assert.equal(process.env.GCLOUD_PROJECT,project);
 assert.equal(process.env.AXIORA_FIREBASE_PROJECT_ID,project);
 assert.equal(process.env.FIREBASE_AUTH_EMULATOR_HOST,'127.0.0.1:9099');
 assert.equal(process.env.FIRESTORE_EMULATOR_HOST,'127.0.0.1:8085');
 assert.equal(process.env.FIREBASE_STORAGE_EMULATOR_HOST,'127.0.0.1:9199');
 const app=initializeApp({projectId:project,storageBucket:project+'.appspot.com'},'pfa-seed');
 const auth=getAuth(app),db=getFirestore(app);const results=[];const tokens={};
 try{
  for(const target of [
   {uid:'TcbOEtaVi0K0UazsJUzWZXp6ef7x',email:'qa-admin@axiora.test',role:'admin'},
   {uid:'gDNlqvAbIUc229opo64gkmSlEpnX',email:'qa-driver@axiora.test',role:'user'}
  ]){
   let user;try{user=await auth.getUserByEmail(target.email);}catch(e){if(e.code!=='auth/user-not-found')throw e;}
   const fields={email:target.email,password:'123456',emailVerified:true,disabled:false};
   user=user?await auth.updateUser(user.uid,fields):await auth.createUser({...fields,uid:target.uid});
   const ref=db.doc('users/'+user.uid);const existing=await ref.get();
   const profile={uid:user.uid,email:target.email,role:target.role};
   if(!existing.exists)profile.createdAt=new Date().toISOString();
   await ref.set(profile,{merge:true});
   const signin=await local('http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake',{
    method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({email:target.email,password:'123456',returnSecureToken:true})});
   assert.equal(signin.status,200,'QA login failed');const signed=await signin.json();
   const claims=JSON.parse(Buffer.from(signed.idToken.split('.')[1],'base64url').toString());
   assert.equal(claims.aud,project);assert.equal(claims.email_verified,true);tokens[target.role]=signed.idToken;
   const own=await local(`http://127.0.0.1:8085/v1/projects/${project}/databases/(default)/documents/users/${user.uid}`,{headers:{Authorization:'Bearer '+signed.idToken}});
   assert.equal(own.status,200,'QA profile read denied');assert.equal((await own.json()).fields.role.stringValue,target.role);
   results.push({email:target.email,uid:user.uid,role:target.role,verified:true,login:'PASS',firestore:'PASS'});
  }
  const admin=results.find(r=>r.role==='admin'),normal=results.find(r=>r.role==='user');
  const adminRoot=resolve(__dirname,'../axiora-admin-main/axiora-admin-frontend');
  const client=createRequire(resolve(adminRoot,'package.json'));
  const service=require('node:fs').readFileSync(resolve(adminRoot,'src/app/core/services/auth.service.ts'),'utf8');
  const source=service.slice(service.indexOf('export async function resolveAdminIdentity('),service.indexOf('export function mapMfaError('));
  assert.ok(source.startsWith('export async function resolveAdminIdentity('));
  const context={exports:{}};
  require('node:vm').runInNewContext(client('typescript').transpileModule(source,{compilerOptions:{module:client('typescript').ModuleKind.CommonJS}}).outputText,context);
  for(const target of results){
   const profile=(await db.doc('users/'+target.uid).get()).data();
   const resolution=await context.exports.resolveAdminIdentity({uid:target.uid,email:target.email,displayName:null},async()=>({exists:true,data:profile}));
   assert.equal(resolution.state.status,target.role==='admin'?'authenticated':'unauthorized','Angular QA role resolution failed');
   target.angularQa=resolution.state.status;
  }
  const call=async(token)=>{
   const response=await local(`http://127.0.0.1:5001/${project}/us-central1/adminDecision`,{method:'POST',headers:{'content-type':'application/json',Authorization:'Bearer '+token},body:'{"data":{}}'});
   return [response.status,(await response.json()).error?.status];
  };
  assert.deepEqual(await call(tokens.admin),[400,'INVALID_ARGUMENT'],'Existing emulator-only admin MFA behavior failed');
  assert.deepEqual(await call(tokens.user),[403,'PERMISSION_DENIED'],'Normal user reached admin callable');
  const other=await local(`http://127.0.0.1:8085/v1/projects/${project}/databases/(default)/documents/users/${admin.uid}`,{headers:{Authorization:'Bearer '+tokens.user}});
  assert.equal(other.status,403,'Normal user read admin profile');
  // A non-sensitive PNG readiness probe, no claims/insurance/vehicle data.
  const name=`users/${normal.uid}/pfa-readiness.png`;const bucket=project+'.appspot.com';
  const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aXioAAAAASUVORK5CYII=','base64');
  const storageBase=`http://127.0.0.1:9199/v0/b/${bucket}/o`;
  const upload=await local(storageBase+'?uploadType=media&name='+encodeURIComponent(name),{method:'POST',headers:{Authorization:'Bearer '+tokens.user,'content-type':'image/png'},body:png});
  assert.equal(upload.status,200,'QA Storage write failed');
  const read=await local(storageBase+'/'+encodeURIComponent(name)+'?alt=media',{headers:{Authorization:'Bearer '+tokens.user}});
  assert.equal(read.status,200,'QA Storage read failed');
  // Storage rules intentionally disallow client delete (request.resource missing).
  const {getStorage}=sdk('firebase-admin/storage');await getStorage(app).bucket(bucket).file(name).delete();
  if(process.argv.includes('--backends')){
   const headers={Authorization:'Bearer '+tokens.user};
   const classes=await local('http://127.0.0.1:5051/api/classes',{headers});assert.equal(classes.status,200,'PanelPilot model load failed');
   const schema=await classes.json();assert.equal(Object.keys(schema.classes).length,6);assert.equal(Object.keys(schema.panel_classes).length,21);
   const ocr=await local('http://127.0.0.1:5050/api/documents/extract',{method:'POST',headers});
   assert.equal(ocr.status,400,'OCR verified-token readiness failed');
  }
  const evidence={project,accounts:results,adminAuthorization:'PASS',normalUserAdminAccess:'DENIED',storage:'PASS',backends:process.argv.includes('--backends')?'PASS':'NOT_TESTED'};
  const output=process.env.AXIORA_PFA_SEED_RESULT;
  if(output)writeFileSync(output,JSON.stringify(evidence,null,2));
  console.log('QA demo accounts, roles, login, Firestore, Functions authorization and Storage: PASS');
 }finally{await db.terminate();await deleteApp(app);}
}
main().catch(e=>{console.error('PFA local QA validation failed: '+e.message);process.exitCode=1;});
