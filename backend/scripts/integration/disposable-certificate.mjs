// Read-only verification and local proof artifact; never provisions or migrates.
import assert from 'node:assert/strict';
import { readFile, writeFile, readdir } from 'node:fs/promises';
import { resolve } from 'node:path';
import { createHash } from 'node:crypto';
import { load,secrets,rawPool,identity,home,root,control } from './disposable-safety.mjs';
assert.deepEqual(process.argv.slice(2),['--verify-disposable']);
let pool,client;
try {
 const m=await load(),s=await secrets();pool=rawPool('axiora_disposable_operator',s.operator);
 client=await pool.connect();await identity(client,'axiora_disposable_operator',m,true);
 await client.query('BEGIN READ ONLY');
 const physical=(await client.query(`SELECT current_database() database,current_user AS role,host(inet_server_addr()) host,
   inet_server_port() port,current_setting('data_directory') directory,current_setting('server_version') version,
   system_identifier::text AS system_identifier FROM pg_control_system()`)).rows[0];
 const history=(await client.query('SELECT version,filename,sha256 FROM axiora.schema_migrations ORDER BY version')).rows;
 assert.deepEqual(history.slice(0,7),m.sourceMigrations);assert.equal(history.length,8);
 for(const e of m.sourceMigrations)assert.equal(createHash('sha256').update(await readFile(resolve(root,'docs/migration/sql',e.filename))).digest('hex'),e.sha256);
 const v008Hash=createHash('sha256').update(await readFile(resolve(root,'MIGRATION-V008-IDEMPOTENCY.sql'))).digest('hex');assert.equal(history[7].sha256,v008Hash);
 const constraints=(await client.query(`SELECT conname,pg_get_constraintdef(oid) definition FROM pg_constraint WHERE conrelid='axiora.constat_response_idempotency'::regclass ORDER BY conname`)).rows;
 const indexes=(await client.query(`SELECT indexname,indexdef FROM pg_indexes WHERE schemaname='axiora' AND tablename='constat_response_idempotency' ORDER BY indexname`)).rows;
 const roles=(await client.query(`SELECT rolname,rolsuper,rolcreatedb,rolcreaterole,rolreplication,rolbypassrls,
   EXISTS(SELECT 1 FROM pg_auth_members WHERE member=r.oid) AS membership FROM pg_roles r WHERE rolname IN ('axiora_app','axiora_auth') ORDER BY rolname`)).rows;
 assert(roles.every(r=>!r.rolsuper&&!r.rolcreatedb&&!r.rolcreaterole&&!r.rolreplication&&!r.rolbypassrls&&!r.membership));
 const users=(await client.query(`SELECT count(*)::int total,bool_and(email LIKE '%@axiora.invalid' AND role='user') all_synthetic FROM axiora.users`)).rows[0];assert(users.all_synthetic);
 const files=(await readdir(home)).filter(p=>p.startsWith('sql-results-'));
 const runs=[];for(const file of files){const result=JSON.parse(await readFile(resolve(home,file),'utf8'));runs.push({...result,artifact:file});}
 runs.sort((a,b)=>a.createdAt.localeCompare(b.createdAt));const latest=runs.at(-1);assert.equal(latest.failed,0);assert.equal(latest.passed,20);
 const protectedIdentities=m.protected.map(p=>({...p,currentSystemIdentifier:control(p.dataDirectory)}));assert(protectedIdentities.every(p=>p.systemIdentifier===p.currentSystemIdentifier));
 const v008=JSON.parse(await readFile(resolve(home,'v008-results.json'),'utf8'));assert.equal(v008.status,'PASS');assert.equal(v008.checksum,v008Hash);
 await client.query('COMMIT');
 const certificate={verifiedAt:new Date().toISOString(),identity:physical,markerVerified:true,roles,history,constraints,indexes,
   syntheticUsers:users,v008,latestSqlRun:latest,protectedIdentities,v007BootstrapAdaptation:m.v007DisposableAdaptation,
   protectedSqlConnectionsPerformed:0,protectedSqlWritesPerformed:0,retainedForInspection:true};
 await writeFile(resolve(home,'validation-final.json'),JSON.stringify(certificate,null,2));
 m.phase='V008-and-real-SQL-validated';m.serverVersion=physical.version;
 await writeFile(resolve(home,'manifest.json'),JSON.stringify(m,null,2));
 console.log(JSON.stringify({status:'VERIFIED',identity:physical,realSqlPassed:latest.passed,realSqlFailed:latest.failed,allAxioraUsersSynthetic:users.all_synthetic,protectedIdentitiesUnchanged:true}));
}catch(e){console.error('Certificate verification failed; '+(e.code??e.name));process.exitCode=1;}
finally{if(client){await client.query('ROLLBACK').catch(()=>{});client.release();}await pool?.end();}
