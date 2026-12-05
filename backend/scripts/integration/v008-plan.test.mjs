import test from 'node:test';
import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import { prepareV008Driver } from './v008-plan.mjs';
const workspace=fileURLToPath(new URL('../../../',import.meta.url));
const target={disposable:true,host:'127.0.0.1',port:55441,database:'axiora_disposable_0123456789abcdef',
 systemIdentifier:'1234567890123456789',marker:'a'.repeat(64),
 dataDirectory:resolve(workspace,'.local/disposable/0123456789abcdef/cluster').replaceAll('\\','/')};
test('V008 preparation rejects every protected target and wrong physical identity',async()=>{
 for(const patch of [{port:5432},{port:55439},{port:55440},{database:'DBAXIORA'},{disposable:false},{host:'localhost'},{dataDirectory:'D:/historical'},{systemIdentifier:'wrong'}]){
  await assert.rejects(prepareV008Driver({...target,...patch}));
 }
});
test('V008 plan is one transaction, journals its checksum, refuses replay/divergence and preserves V001-V007',async()=>{
 const {sql,checksum}=await prepareV008Driver(target);
 assert.match(checksum,/^[a-f0-9]{64}$/);assert.match(sql,/^\\set ON_ERROR_STOP on\nBEGIN;/);
 assert.match(sql,/pg_control_system/);assert.match(sql,/Expected V001-V007 only/);
 assert.match(sql,/Unjournaled\/divergent/);assert.match(sql,/GRANT SELECT, INSERT .* TO axiora_app/);
 assert.match(sql,/INSERT INTO axiora.schema_migrations/);assert(sql.includes(checksum));
 assert.match(sql,/SET CONSTRAINTS ALL IMMEDIATE;\nCOMMIT;/);
 assert.doesNotMatch(sql,/CREATE TABLE IF NOT EXISTS|ON DELETE CASCADE|DROP |TRUNCATE |GRANT .* TO axiora_auth/);
});
test('legacy SQL entry points refuse before credentials or database access',async()=>{
 for(const name of ['new-endpoints.mjs','execute-new-endpoints.mjs']){
  const result=spawnSync(process.execPath,[fileURLToPath(new URL(name,import.meta.url)),'--execute-isolated'],{encoding:'utf8',timeout:15000,windowsHide:true});
  assert.notEqual(result.status,0);assert.match(result.stderr,/BLOCKED/);
 }
});
test('launchers inject app-role services and preserve the two fixed E2E targets',async()=>{
 for(const name of ['flutter-e2e.mjs','flutter-isolated.mjs']){
  const source=await readFile(new URL('../dev/'+name,import.meta.url),'utf8');
  assert.match(source,/import { resolve } from 'node:path'/);
  assert.match(source,/createEvidenceService\(appPool,/);assert.match(source,/createWorkflowService\(appPool\)/);
  assert.match(source,/constats, profiles, evidence, workflow\)/);
  const parsed=spawnSync(process.execPath,['--check',fileURLToPath(new URL('../dev/'+name,import.meta.url))],{encoding:'utf8',windowsHide:true});
  assert.equal(parsed.status,0,parsed.stderr);
 }
 const e2e=await readFile(new URL('../dev/flutter-e2e-safety.mjs',import.meta.url),'utf8');
 const isolated=await readFile(new URL('safety.mjs',import.meta.url),'utf8');
 assert.match(e2e,/55440/);assert.match(e2e,/axiora_flutter_e2e/);assert.match(isolated,/55439/);
});
