// Authorized creation of ONE absent disposable target; no reuse, restore, cleanup or protected SQL.
import assert from 'node:assert/strict';
import { mkdir, readFile, writeFile, access } from 'node:fs/promises';
import { resolve } from 'node:path';
import { randomBytes, createHash } from 'node:crypto';
import { createServer } from 'node:net';
import { spawn, spawnSync } from 'node:child_process';
import { root,home,cluster,target,bin,physical,control,native,powershell,childEnv,rawPool,identity } from './disposable-safety.mjs';
assert.deepEqual(process.argv.slice(2),['--create-authorized-disposable']);
let stage='preflight';const pools=[];
try {
  await physical(resolve(root,'.local'));
  await assert.rejects(access(cluster),{code:'ENOENT'});
  await assert.rejects(access(home),{code:'ENOENT'});
  await new Promise((ok,bad)=>{const s=createServer();s.once('error',bad);s.listen({host:target.host,port:target.port,exclusive:true},()=>s.close(ok));});
  const protectedPaths=[{port:5432,dataDirectory:'C:/Program Files/PostgreSQL/17/data'},
    {port:55439,dataDirectory:resolve(root,'.local/constats-it/cluster')},
    {port:55440,dataDirectory:resolve(root,'.local/flutter-e2e/cluster')}];
  for(const item of protectedPaths) {
    await physical(item.dataDirectory);item.systemIdentifier=control(item.dataDirectory);
    const pid=(await readFile(resolve(item.dataDirectory,'postmaster.pid'),'utf8')).trim().split(/\r?\n/);
    assert.equal(Number(pid[3]),item.port);assert.equal(resolve(pid[1]),resolve(item.dataDirectory));
    if(item.port!==5432) {
      const m=JSON.parse(await readFile(resolve(item.dataDirectory,'../manifest.json'),'utf8'));
      assert.equal(m.systemIdentifier,item.systemIdentifier);assert.equal(m.target.port,item.port);
    }
  }
  assert.equal(new Set(protectedPaths.map(p=>p.systemIdentifier)).size,3);
  const manifestEntries=JSON.parse(await readFile(resolve(root,'docs/migration/sql/manifest.json'),'utf8'));
  const sources=[];
  for(const e of manifestEntries) {
    const bytes=await readFile(resolve(root,'docs/migration/sql',e.filename));
    assert.equal(createHash('sha256').update(bytes).digest('hex'),e.sha256);sources.push(bytes.toString('utf8'));
  }
  assert.equal(sources.length,7);
  const credentials=Object.fromEntries(['operator','owner','app','auth'].map(k=>[k,randomBytes(32).toString('hex')]));
  for(const key of ['operator','owner','app','auth'])assert.match(credentials[key],/^[a-f0-9]{64}$/);
  stage='allocate-new-root';await mkdir(home);await physical(home);
  const sid=powershell('[System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value');
  assert.match(sid,/^S-1-[0-9-]+$/);
  const acl=spawnSync('icacls.exe',[home,'/inheritance:r','/grant:r',`*${sid}:(OI)(CI)F`,'*S-1-5-18:(OI)(CI)F'],{encoding:'utf8',windowsHide:true,env:childEnv()});
  assert.equal(acl.status,0,'Private directory ACL failed');
  const encrypted=powershell('$s=ConvertTo-SecureString ([Console]::In.ReadToEnd()) -AsPlainText -Force;try {ConvertFrom-SecureString $s} finally {$s.Dispose()}',JSON.stringify(credentials));
  await writeFile(resolve(home,'credentials.dpapi'),encrypted,{flag:'wx'});
  stage='initdb-new-directory-only';
  const pipeName='\\\\.\\pipe\\axiora-init-'+randomBytes(16).toString('hex');
  const passwordPipe=createServer(socket=>{socket.end(credentials.operator+'\n');});
  await new Promise((ok,bad)=>{passwordPipe.once('error',bad);passwordPipe.listen(pipeName,ok);});
  try {
    await new Promise((ok,bad)=>{
      const child=spawn(resolve(bin,'initdb.exe'),['-D',cluster,'-U','axiora_disposable_operator','--auth=scram-sha-256','--pwfile='+pipeName,'--encoding=UTF8','--locale=C','--no-clean','--no-instructions'],{stdio:'ignore',windowsHide:true,env:childEnv()});
      child.once('error',bad);child.once('close',code=>code===0?ok():bad(new Error('initdb failed; private details suppressed')));
    });
  }finally{passwordPipe.close();}
  await physical(cluster);const systemIdentifier=control(cluster);
  assert(!protectedPaths.some(p=>p.systemIdentifier===systemIdentifier));
  const marker=randomBytes(32).toString('hex');
  const manifest={format:1,disposable:true,target,dataDirectory:cluster,systemIdentifier,marker,version:17,protected:protectedPaths,sourceMigrations:manifestEntries,createdAt:new Date().toISOString(),phase:'initialized'};
  await writeFile(resolve(cluster,'AXIORA_IT_MARKER'),marker,{flag:'wx'});
  await writeFile(resolve(home,'manifest.json'),JSON.stringify(manifest,null,2),{flag:'wx'});
  // New cluster only. Avoid ever logging statements containing bootstrap role passwords.
  await writeFile(resolve(cluster,'postgresql.auto.conf'),"listen_addresses = '127.0.0.1'\nport = 55441\nlog_statement = 'none'\nlog_min_error_statement = 'panic'\nlog_min_messages = 'panic'\n",{flag:'w'});
  stage='start-new-cluster';native('pg_ctl',['-D',cluster,'-l',resolve(home,'postgres.log'),'-w','start']);
  const admin=rawPool('axiora_disposable_operator',credentials.operator,'postgres');pools.push(admin);
  const pre=(await admin.query("SELECT current_setting('data_directory') directory,inet_server_port() port,system_identifier::text id FROM pg_control_system()")).rows[0];
  assert.equal(resolve(pre.directory),cluster);assert.equal(pre.port,55441);assert.equal(pre.id,systemIdentifier);
  stage='new-roles-and-database';
  for(const [key,name] of [['owner','axiora_owner'],['app','axiora_app'],['auth','axiora_auth']]) {
    await admin.query(`CREATE ROLE ${name} LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD '${credentials[key]}'`);
  }
  await admin.query('CREATE DATABASE axiora_disposable_it OWNER axiora_owner ENCODING \'UTF8\' TEMPLATE template0');
  const op=rawPool('axiora_disposable_operator',credentials.operator);pools.push(op);
  await op.query('REVOKE ALL ON DATABASE axiora_disposable_it FROM PUBLIC; GRANT CONNECT ON DATABASE axiora_disposable_it TO axiora_owner,axiora_app,axiora_auth');
  await op.query('REVOKE ALL ON SCHEMA public FROM PUBLIC');
  await op.query(`CREATE SCHEMA axiora_it; CREATE TABLE axiora_it.identity(marker text PRIMARY KEY CHECK(marker ~ '^[a-f0-9]{64}$')); REVOKE ALL ON SCHEMA axiora_it FROM PUBLIC`);
  await op.query('INSERT INTO axiora_it.identity VALUES($1)',[marker]);
  await op.query('GRANT USAGE ON SCHEMA axiora_it TO axiora_owner,axiora_app,axiora_auth; GRANT SELECT ON axiora_it.identity TO axiora_owner,axiora_app,axiora_auth; GRANT EXECUTE ON FUNCTION pg_control_system() TO axiora_owner; GRANT pg_read_all_settings TO axiora_owner');
  await identity(op,'axiora_disposable_operator',manifest,true);
  const owner=rawPool('axiora_owner',credentials.owner);pools.push(owner);
  stage='fresh-schema-V001-V007';const c=await owner.connect();
  try {
    await c.query('BEGIN');
    for(const [index,original] of sources.entries()) {
      let sql=original;
      if(index===6) {
        assert.equal((sql.match(/current_database\(\) <> 'DBAXIORA'/g)||[]).length,1);
        assert.equal((sql.match(/inet_server_port\(\) IS DISTINCT FROM 5432/g)||[]).length,1);
        sql=sql.replace("current_database() <> 'DBAXIORA'","current_database() <> 'axiora_disposable_it'").replace('inet_server_port() IS DISTINCT FROM 5432','inet_server_port() IS DISTINCT FROM 55441');
        manifest.v007DisposableAdaptation={originalSha256:manifestEntries[index].sha256,executedSha256:createHash('sha256').update(sql).digest('hex'),changes:['database guard DBAXIORA -> axiora_disposable_it','port guard 5432 -> 55441']};
      }
      await c.query(sql);
      const e=manifestEntries[index];await c.query('INSERT INTO axiora.schema_migrations(version,filename,sha256) VALUES($1,$2,$3)',[e.version,e.filename,e.sha256]);
    }
    await c.query('COMMIT');
  }catch(e){await c.query('ROLLBACK');throw e;}finally{c.release();}
  manifest.phase='schema-v007-verified';await writeFile(resolve(home,'manifest.json'),JSON.stringify(manifest,null,2));
  await identity(op,'axiora_disposable_operator',manifest,true);
  console.log(JSON.stringify({status:'CREATED',target,systemIdentifier,dataDirectory:cluster,version:17,protectedIdentities:protectedPaths,credentials:'DPAPI; private ACL; never printed'}));
} catch(e) {console.error('BLOCKED at '+stage+'; private details suppressed. Any new artifacts retained; no cleanup/reinitialization attempted.');process.exitCode=1;}
finally {await Promise.all(pools.map(p=>p.end()));}
