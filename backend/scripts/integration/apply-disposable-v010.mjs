import assert from 'node:assert/strict';
import { readFile,writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { randomUUID,createHash } from 'node:crypto';
import { load,secrets,rawPool,identity,home,root } from './disposable-safety.mjs';
assert.deepEqual(process.argv.slice(2),['--execute-disposable-v010']);
let pool,c;
try {
 const m=await load(),s=await secrets();pool=rawPool('axiora_owner',s.owner);c=await pool.connect();
 await identity(c,'axiora_owner',m);const physical=(await c.query("SELECT current_setting('data_directory') directory,system_identifier::text id FROM pg_control_system()")).rows[0];
 assert.equal(resolve(physical.directory),resolve(m.dataDirectory));assert.equal(physical.id,m.systemIdentifier);
 const h=(await c.query('SELECT version,filename,sha256 FROM axiora.schema_migrations ORDER BY version')).rows;
 assert([9,10].includes(h.length));assert.deepEqual(h.slice(0,7),m.sourceMigrations);
 for(const e of h)assert.equal(createHash('sha256').update(await readFile(resolve(root,e.version<=7?'docs/migration/sql/'+e.filename:e.filename))).digest('hex'),e.sha256);
 const file='MIGRATION-V010-CONTRACT-REPLACEMENT-FK.sql',ddl=await readFile(resolve(root,file),'utf8'),sha=createHash('sha256').update(ddl).digest('hex');
 await c.query('BEGIN');await c.query("SET LOCAL lock_timeout='3s';SET LOCAL statement_timeout='15s';SELECT pg_advisory_xact_lock(170010,55441)");
 if(h.length===9){await c.query(ddl);await c.query('INSERT INTO axiora.schema_migrations(version,filename,sha256) VALUES(10,$1,$2)',[file,sha]);}
 else assert.equal(h[9].sha256,sha);
 const fk=(await c.query("SELECT condeferrable,condeferred,convalidated FROM pg_constraint WHERE conrelid='axiora.insurance_user_links'::regclass AND conname='insurance_user_links_replaced_by_fkey'")).rows[0];
 assert.deepEqual(fk,{condeferrable:true,condeferred:true,convalidated:true});await c.query('COMMIT');
 const artifact='v010-results-'+randomUUID()+'.json';await writeFile(resolve(home,artifact),JSON.stringify({status:'PASS',identity:m.target,systemIdentifier:m.systemIdentifier,checksum:sha,fk,applied:h.length===9},null,2),{flag:'wx'});
 console.log('V010 PASS; '+artifact);
}catch(e){await c?.query('ROLLBACK').catch(()=>{});console.error('V010 BLOCKED; '+(e.code??e.name));process.exitCode=1;}
finally{c?.release();await pool?.end();}
