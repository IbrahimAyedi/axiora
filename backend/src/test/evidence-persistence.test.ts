import test from 'node:test';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { createEvidenceService, publishEvidenceBytes, type EvidenceUpload } from '../evidence.js';
import { ConstatError } from '../constats.js';
import type { AuthPool, AuthClient } from '../auth.js';
const bytes=Buffer.from([137,80,78,71,13,10,26,10]);
const input:EvidenceUpload={scanId:'scan',scanType:'vehicle_photo',purpose:'photo',position:0,contentType:'image/png',base64:bytes.toString('base64')};
// A transaction/parent-lock model plus real local files. Never opens a DB socket.
class EvidenceMemory implements AuthPool {
 tail=Promise.resolve(); row:Record<string,any>|null=null; status='draft'; fail=''; commits=0;
 readonly target:string;
 constructor(target:string) {this.target=target;}
 async connect():Promise<AuthClient> {
  let unlock!:()=>void;const before=this.tail;this.tail=new Promise<void>(r=>{unlock=r;});await before;
  let backup:Record<string,any>|null=null;let pending:Record<string,any>={};let wrote=false;const db=this;
  return { release(){unlock();},async query<T>(sql:string,v:readonly any[]=[]){
   const result=(rows:any[]=[],rowCount=rows.length)=>({rows:rows as T[],rowCount});
   if(sql==='BEGIN'){backup=structuredClone(db.row);return result();}
   if(sql==='ROLLBACK'){db.row=backup;return result();}
   if(sql==='COMMIT'){
    if(db.fail==='commit'){db.fail='';throw new Error('simulated commit failure');}
    if(db.row && wrote) assert.equal((await readFile(db.target)).toString('base64'), input.base64);
    db.commits++;return result();
   }
   if(sql.includes('JOIN axiora.constat_parties')) return result(db.status==='submitted' && v[0]==='owner' && v[1]==='constat' && v[2]==='party-b' ? [{}] : []);
   if(sql.includes('SELECT status'))return result(v[0]==='owner'?[{status:db.status}]:[]);
   if(sql.includes('SELECT f.storage_key')||sql.includes('SELECT f.sha256'))return result(db.row?[db.row]:[]);
   if(sql.includes('INSERT INTO axiora.evidence_files')){
    wrote=true;
    assert((await readFile(db.target)).length>0,'bytes must exist before ready insert');
    if(db.fail==='insert'){db.fail='';throw new Error('simulated insert failure');}
    pending={sha256:v[3],byte_length:v[4],content_type:v[5],storage_key:v[2],state:'ready'};return result([],1);
   }
   if(sql.includes('INSERT INTO axiora.document_scans')){pending.scan_type=v[2];return result([],1);}
   if(sql.includes('INSERT INTO axiora.constat_scan_links')){db.row={...pending,purpose:v[3],position:v[4]};return result([],1);}
   if(sql.includes('UPDATE axiora.official_form_parties') || sql.includes('UPDATE axiora.constats')) return result([],1);
   throw new Error('Unmodeled query: '+sql);
  }};
 }
}
async function setup(t:import('node:test').TestContext){
 const root=await mkdtemp(join(tmpdir(),'axiora-evidence-unit-'));t.after(()=>rm(root,{recursive:true,force:true}));
 const target=join(root,'owner','constat','scan.bin');const db=new EvidenceMemory(target);
 return {root,target,db,service:createEvidenceService(db,root)};
}
const status=(code:number)=>(e:unknown)=>e instanceof ConstatError&&e.statusCode===code;
async function noTemps(root:string){const paths=await readdir(root,{recursive:true});assert.equal(paths.filter(p=>p.endsWith('.tmp')).length,0);}
test('ten concurrent absent scan uploads deduplicate, leave one file and no temporary files',async t=>{
 const f=await setup(t);const results=await Promise.all(Array.from({length:10},()=>f.service.upload('owner','constat',input)));
 assert(results.every(r=>r.sha256===results[0].sha256));assert.deepEqual(await readFile(f.target),bytes);await noTemps(f.root);
});
test('different concurrent bytes cannot overwrite or remove the winner',async t=>{
 const f=await setup(t);const altered={...input,base64:Buffer.concat([bytes,Buffer.from([1])]).toString('base64')};
 const result=await Promise.allSettled([f.service.upload('owner','constat',input),f.service.upload('owner','constat',altered)]);
 assert.equal(result[0].status,'fulfilled');assert.equal(result[1].status,'rejected');assert.deepEqual(await readFile(f.target),bytes);await noTemps(f.root);
});
for(const failure of ['insert','commit'])test(`SQL ${failure} failure leaves recoverable orphan, retry adopts identical bytes`,async t=>{
 const f=await setup(t);f.db.fail=failure;
 await assert.rejects(f.service.upload('owner','constat',input),status(500));assert.equal(f.db.row,null);
 assert.deepEqual(await readFile(f.target),bytes);
 await f.service.upload('owner','constat',input);assert.equal((f.db.row as Record<string,any>|null)?.state,'ready');await noTemps(f.root);
});
test('process-stop window before SQL is recoverable without replacing a published file',async t=>{
 const f=await setup(t);
 const moduleUrl=new URL('../evidence.js',import.meta.url).href;
 const child=spawnSync(process.execPath,['--input-type=module','-e',
   `import {publishEvidenceBytes} from ${JSON.stringify(moduleUrl)}; await publishEvidenceBytes(process.argv[1],Buffer.from(process.argv[2],'base64')); process.exit(73);`,f.target,bytes.toString('base64')],
   {encoding:'utf8',windowsHide:true,timeout:10000});
 assert.equal(child.status,73,child.stderr); // real terminated process, no SQL registration
 await assert.rejects(publishEvidenceBytes(f.target,Buffer.concat([bytes,Buffer.from([1])])),status(409));
 await f.service.upload('owner','constat',input);assert.equal((f.db.row as Record<string,any>|null)?.state,'ready');await noTemps(f.root);
});
test('publication is atomic and never overwrites even without a DB lock',async t=>{
 const f=await setup(t);const results=await Promise.allSettled(Array.from({length:12},(_,i)=>publishEvidenceBytes(f.target,i%2?bytes:Buffer.concat([bytes,Buffer.from([1])]))));
 assert(results.some(r=>r.status==='fulfilled'));assert(results.some(r=>r.status==='rejected'));
 const stored=await readFile(f.target);assert(stored.equals(bytes)||stored.equals(Buffer.concat([bytes,Buffer.from([1])])));await noTemps(f.root);
});
test('storage failure commits no ready metadata',async t=>{
 const f=await setup(t);const blocked=join(f.root,'blocked');await writeFile(blocked,'ordinary file');
 const service=createEvidenceService(f.db,blocked);
 await assert.rejects(service.upload('owner','constat',input),status(500));assert.equal(f.db.row,null);
});
test('dedup verifies bytes, missing file repair and ownership/state checks',async t=>{
 const f=await setup(t);await f.service.upload('owner','constat',input);
 await rm(f.target);await f.service.upload('owner','constat',input);assert.deepEqual(await readFile(f.target),bytes);
 await writeFile(f.target,'corruption');await assert.rejects(f.service.upload('owner','constat',input),status(409));
 await assert.rejects(f.service.read('owner','constat','scan'),status(409));
 await assert.rejects(f.service.upload('third','constat',input),status(404));
 f.db.status='submitted';await assert.rejects(f.service.upload('owner','constat',input),status(409));await noTemps(f.root);
});

test('associated B can reload immutable original only after submission; unrelated users remain denied',async t=>{
 const f=await setup(t); await f.service.upload('owner','constat',input);
 await assert.rejects(f.service.read('owner','constat','scan','party-b'),status(404));
 f.db.status='submitted';
 assert.deepEqual((await f.service.read('owner','constat','scan','party-b')).bytes,bytes);
 await assert.rejects(f.service.read('owner','constat','scan','unrelated'),status(404));
 assert.deepEqual((await f.service.read('owner','constat','scan')).bytes,bytes);
});
