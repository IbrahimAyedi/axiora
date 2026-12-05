import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { identity,home,root,target } from './disposable-safety.mjs';
test('SQL identity rejects protected endpoint, wrong role, marker, replication and version before any write',async()=>{
 const m={marker:'a'.repeat(64)};
 const valid={db:target.database,role:'axiora_app',host:'127.0.0.1',port:55441,version:170011,replication:'origin'};
 for(const patch of [{db:'DBAXIORA'},{port:5432},{port:55439},{port:55440},{role:'axiora_auth'},{replication:'replica'},{version:160000},{host:'localhost'}]){
  const client={query:async()=>({rows:[{...valid,...patch}]})};await assert.rejects(identity(client,'axiora_app',m));
 }
 await assert.rejects(identity({query:async sql=>({rows:[sql.includes('current_database')?valid:{marker:'wrong'}]})},'axiora_app',m));
});
test('provisioner refuses existing disposable directory without initdb, start or SQL',async()=>{
 const before=await readFile(resolve(home,'manifest.json'),'utf8');
 const r=spawnSync(process.execPath,[resolve(root,'backend/scripts/integration/provision-disposable.mjs'),'--create-authorized-disposable'],{encoding:'utf8',windowsHide:true,timeout:15000});
 assert.equal(r.status,1);assert.match(r.stderr,/BLOCKED at preflight/);
 assert.equal(await readFile(resolve(home,'manifest.json'),'utf8'),before);
});
