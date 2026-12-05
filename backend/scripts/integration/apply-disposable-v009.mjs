import assert from 'node:assert/strict';
import { readFile,writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { randomUUID,createHash } from 'node:crypto';
import { load,secrets,rawPool,identity,home,root } from './disposable-safety.mjs';
assert.deepEqual(process.argv.slice(2),['--execute-disposable-v009']);
const pools=[];let client;let stage='identity';
try {
 const m=await load(),s=await secrets();
 const op=rawPool('axiora_disposable_operator',s.operator);pools.push(op);await identity(op,'axiora_disposable_operator',m,true);
 const owner=rawPool('axiora_owner',s.owner);pools.push(owner);client=await owner.connect();await identity(client,'axiora_owner',m);
 const file='MIGRATION-V009-CONTRACT-IDENTITY.sql',ddl=await readFile(resolve(root,file),'utf8'),sha=createHash('sha256').update(ddl).digest('hex');
 stage='baseline-history';const history=(await client.query('SELECT version,filename,sha256 FROM axiora.schema_migrations ORDER BY version')).rows;
 assert.deepEqual(history.slice(0,7),m.sourceMigrations);assert([8,9].includes(history.length));
 for(const e of history) assert.equal(createHash('sha256').update(await readFile(resolve(root,e.version<=7?'docs/migration/sql/'+e.filename:e.filename))).digest('hex'),e.sha256);
 stage='transactional-migration';
 await client.query('BEGIN');await client.query("SET LOCAL lock_timeout='3s';SET LOCAL statement_timeout='30s';SELECT pg_advisory_xact_lock(170009,55441)");
 await identity(op,'axiora_disposable_operator',m,true);await identity(client,'axiora_owner',m);
 if(history.length===8){
  assert.equal((await client.query("SELECT to_regprocedure('axiora.canonical_insurance_contract(text)') f")).rows[0].f,null,'Divergent unjournaled function');
  await client.query(ddl);
  await client.query('INSERT INTO axiora.schema_migrations(version,filename,sha256) VALUES(9,$1,$2)',[file,sha]);
 }else{assert.equal(history[8].filename,file);assert.equal(history[8].sha256,sha);}
 const {rows:[acl]}=await client.query(`SELECT has_function_privilege('axiora_app','axiora.canonical_insurance_contract(text)','EXECUTE') app_normalize,
   has_function_privilege('axiora_auth','axiora.canonical_insurance_contract(text)','EXECUTE') auth_normalize,
   has_any_column_privilege('axiora_auth','axiora.insurance_user_links','SELECT,INSERT,UPDATE,REFERENCES') auth_registry`);
 assert.deepEqual(acl,{app_normalize:true,auth_normalize:false,auth_registry:false});
 await client.query('COMMIT');
 const artifact='v009-results-'+randomUUID()+'.json';
 await writeFile(resolve(home,artifact),JSON.stringify({status:'PASS',identity:m.target,systemIdentifier:m.systemIdentifier,checksum:sha,acl,applied:history.length===8,originalMigrationsUnchanged:true},null,2),{flag:'wx'});
 console.log('V009 PASS; proof '+artifact+'; '+(history.length===8?'applied only to disposable':'already journaled, verified without replay'));
}catch(e){await client?.query('ROLLBACK').catch(()=>{});console.error('V009 BLOCKED at '+stage+'; '+(e.code??e.name)+'; private details suppressed');process.exitCode=1;}
finally{client?.release();await Promise.all(pools.map(p=>p.end()));}
