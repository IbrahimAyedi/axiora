// TASK 5C.2-B: explicitly authorized one-shot local provisioning. No reset/teardown.
import assert from 'node:assert/strict';
import { readFile, writeFile, realpath, stat, readdir } from 'node:fs/promises';
import { spawnSync, spawn } from 'node:child_process';
import { randomBytes, createHash } from 'node:crypto';
import { createServer } from 'node:net';
import { resolve } from 'node:path';
import pg from 'pg';
import { root, sandbox, target, approval } from './safety.mjs';

const cluster = resolve(sandbox, 'cluster');
const bin = 'C:/Program Files/PostgreSQL/17/bin/';
const env = { ...process.env };
for (const key of Object.keys(env)) if (/^PG/i.test(key) || key === 'DATABASE_URL') delete env[key];
const run = (exe, args, extra = {}, input) => {
  const r = spawnSync(exe, args, { cwd: resolve(root, 'backend'), env: { ...env, ...extra },
    input, encoding: 'utf8', windowsHide: true, timeout: 60000, maxBuffer: 8 * 1024 * 1024 });
  if (r.status !== 0) { const e = new Error('Controlled subprocess failed'); e.stage = exe.split('/').at(-1); throw e; }
  return r.stdout;
};
const hash = bytes => createHash('sha256').update(bytes).digest('hex');
const normalized = sql => sql.replace(/\\(?:un)?restrict[^\r\n]*/g, '').replace(/^--.*$/gm, '').replace(/\r/g, '').trim();
const connect = async (database, password) => {
  const c = new pg.Client({ ...target, database, user: 'axiora_it_operator', password, connectionTimeoutMillis: 3000 });
  await c.connect();
  const { rows: [r] } = await c.query(`SELECT current_database() AS db, host(inet_server_addr()) AS host,
    inet_server_port() AS port,current_setting('data_directory') AS directory,
    current_setting('server_version') AS version,system_identifier::text AS id FROM pg_control_system()`);
  assert.equal(r.db, database); assert.equal(r.host, target.host); assert.equal(r.port, target.port);
  assert.equal(resolve(r.directory), cluster); assert.equal(r.version, '17.11');
  assert.equal(await realpath(cluster), cluster);
  return { c, identity: r };
};

let stage = 'preflight';
try {
  assert.equal(process.argv[2], '--authorized-task-5c2b');
  const resumeInit = process.argv[3] === '--resume-before-initdb';
  await assert.rejects(stat(cluster), e => e.code === 'ENOENT');
  try {
    await stat(sandbox);
    assert.equal(await realpath(sandbox), sandbox);
    assert.deepEqual((await readdir(sandbox)).sort(), resumeInit
      ? ['credentials.dpapi','schema-only.sql','schema-owner.sql']
      : ['schema-owner.sql'], 'Only expected staging files may exist; never reset');
  } catch (e) { if (e.code !== 'ENOENT') throw e; }
  await new Promise((ok, no) => { const s = createServer(); s.once('error', no); s.listen(target.port, target.host, () => s.close(ok)); });
  assert.match(run(bin + 'postgres.exe', ['--version']), /17\.11/);
  // Resume from the operator-supplied schema-only export. No connection to DBAXIORA.
  delete env.AXIORA_IT_SOURCE_OWNER_PASSWORD;
  const migrations = JSON.parse((await readFile(new URL('./migration-hashes.json', import.meta.url),'utf8')).replace(/^\uFEFF/,''));
  assert.equal(migrations.length,7);
  for (const m of migrations) assert.equal(hash(await readFile(resolve(root,'docs/migration/sql',m.file))),m.sha256);
  assert.equal(await realpath(sandbox), sandbox);
  stage = 'supplied schema verification';
  const supplied = await readFile(resolve(sandbox,'schema-owner.sql'));
  assert.equal(supplied.length,116609);
  assert.equal(hash(supplied),'1fc331412e10b4f62738f674307b08079ec97d4288a3f49887c30341a6f43d0b');
  assert.equal(await realpath(resolve(sandbox,'schema-owner.sql')),resolve(sandbox,'schema-owner.sql'));
  const schema = supplied.toString('utf8');
  assert.match(schema,/-- Dumped from database version 17\.11/);
  assert.match(schema,/-- PostgreSQL database dump complete/);
  assert.ok(!/^COPY /m.test(schema) && !/^INSERT INTO /m.test(schema));
  assert.ok(!/^\\(?:connect|include|i |!)/m.test(schema));
  if (resumeInit) assert.equal(hash(await readFile(resolve(sandbox,'schema-only.sql'))),hash(supplied));
  else await writeFile(resolve(sandbox,'schema-only.sql'),supplied,{flag:'wx'});
  console.log('PASS supplied schema-only export integrity; no connection to source database');

  stage = 'cluster initialization';
  const credentials = resumeInit ? JSON.parse(run('powershell.exe',['-NoProfile','-NonInteractive','-Command',
    '$s=ConvertTo-SecureString ([Console]::In.ReadToEnd().Trim()); [System.Net.NetworkCredential]::new("",$s).Password'],
    {},await readFile(resolve(sandbox,'credentials.dpapi'),'utf8')))
    : Object.fromEntries(['operator','app','auth'].map(k => [k, randomBytes(32).toString('base64url')]));
  // Retain only Windows-current-user DPAPI encrypted credentials, never plaintext on disk/logs.
  if (!resumeInit) {
    const encrypted = run('powershell.exe', ['-NoProfile','-NonInteractive','-Command',
    '$v=[Console]::In.ReadToEnd(); ConvertTo-SecureString -String $v -AsPlainText -Force | ConvertFrom-SecureString'], {}, JSON.stringify(credentials));
    await writeFile(resolve(sandbox, 'credentials.dpapi'), encrypted, { flag: 'wx' });
  }
  // Named pipe: initdb reads --pwfile without interactive console or plaintext disk file.
  const pipeName = '\\\\.\\pipe\\axiora-it-initdb-' + randomBytes(16).toString('hex');
  const passwordPipe = createServer(socket => { socket.on('error',()=>{}); socket.end(credentials.operator+'\n'); });
  await new Promise((ok,no) => { passwordPipe.once('error',no); passwordPipe.listen(pipeName,ok); });
  try {
    await new Promise((ok,no) => {
      const p=spawn(bin+'initdb.exe',['-D',cluster,'-U','axiora_it_operator','--encoding=UTF8','--locale=C',
        '--auth-host=scram-sha-256','--auth-local=scram-sha-256','--no-clean','--pwfile='+pipeName],
        {env,cwd:resolve(root,'backend'),windowsHide:true,stdio:['ignore','pipe','pipe']});
      p.stdout.resume(); p.stderr.resume(); p.on('error',no);
      p.on('close',code => code===0 ? ok() : no(Object.assign(new Error('initdb failed'),{stage:'initdb.exe'})));
    });
  } finally { passwordPipe.close(); }
  run(bin + 'pg_ctl.exe', ['-D',cluster,'-l',resolve(sandbox,'postgres.log'),'-o','-h 127.0.0.1 -p 55439','-w','start']);
  let { c, identity } = await connect('postgres', credentials.operator);
  console.log('PASS actual cluster data_directory/port/address/version/system identity before SQL writes');
  stage = 'isolated roles/database';
  // Disable query/error statement logging before any statement containing a test password.
  await c.query("SET log_statement='none'; SET log_min_error_statement='panic'; SET log_min_messages='panic'");
  await c.query("ALTER SYSTEM SET log_min_error_statement='panic'");
  await c.query('SELECT pg_reload_conf()');
  await c.query('CREATE ROLE axiora_owner NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS');
  for (const r of ['app','auth']) {
    // Password characters are restricted base64url, no SQL metacharacters.
    assert.match(credentials[r], /^[A-Za-z0-9_-]+$/);
    await c.query(`CREATE ROLE axiora_${r} LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD '${credentials[r]}'`);
  }
  await c.query('CREATE DATABASE axiora_constats_it OWNER axiora_owner');
  await c.query('REVOKE ALL ON DATABASE axiora_constats_it FROM PUBLIC');
  await c.query('GRANT CONNECT ON DATABASE axiora_constats_it TO axiora_app,axiora_auth,axiora_it_operator');
  await c.end();
  ({ c, identity } = await connect(target.database, credentials.operator));
  stage = 'schema restoration';
  const itEnv = { PGPASSWORD: credentials.operator };
  run(bin + 'psql.exe', ['-X','-w','-v','ON_ERROR_STOP=1','-h',target.host,'-p',String(target.port),'-U','axiora_it_operator',
    '-d',target.database,'-f',resolve(sandbox,'schema-only.sql')], itEnv);
  const restored = run(bin + 'pg_dump.exe', ['-w','-h',target.host,'-p',String(target.port),'-U','axiora_it_operator',
    '-d',target.database,'--schema-only','--schema=axiora','--format=plain'], itEnv);
  await writeFile(resolve(sandbox,'schema-restored.sql'),restored);
  assert.equal(normalized(restored), normalized(schema), 'Schema/owners/ACL/functions/triggers must be equivalent');
  console.log('PASS complete schema/ACL/function/trigger equivalence (normalized schema-only dumps)');
  stage = 'isolated marker and manifest';
  const marker = randomBytes(32).toString('hex');
  await c.query(`CREATE SCHEMA axiora_it AUTHORIZATION axiora_it_operator;
    REVOKE ALL ON SCHEMA axiora_it FROM PUBLIC;
    CREATE TABLE axiora_it.identity(marker text PRIMARY KEY CHECK(marker ~ '^[0-9a-f]{64}$'));
    REVOKE ALL ON axiora_it.identity FROM PUBLIC;
    GRANT USAGE ON SCHEMA axiora_it TO axiora_app,axiora_auth;
    GRANT SELECT ON axiora_it.identity TO axiora_app,axiora_auth`);
  await c.query('INSERT INTO axiora_it.identity(marker) VALUES($1)',[marker]);
  await writeFile(resolve(cluster,'AXIORA_IT_MARKER'),marker+'\n',{ flag:'wx' });
  await writeFile(resolve(sandbox,'manifest.json'),JSON.stringify({format:1,target,dataDirectory:cluster,
    systemIdentifier:identity.id,marker,schemaSha256:hash(schema)},null,2),{flag:'wx'});
  await c.end();
  stage = 'integration execution';
  const test = spawnSync(process.execPath, ['scripts/integration/run.mjs','--execute-isolated'], {
    cwd:resolve(root,'backend'),env:{...env,AXIORA_IT_APPROVAL:approval,AXIORA_IT_OPERATOR_PASSWORD:credentials.operator,
      AXIORA_IT_APP_PASSWORD:credentials.app,AXIORA_IT_AUTH_PASSWORD:credentials.auth},
    encoding:'utf8',windowsHide:true,timeout:120000,maxBuffer:1024*1024 });
  await writeFile(resolve(sandbox,'integration-results.txt'), test.stdout + test.stderr);
  process.stdout.write(test.stdout); process.stderr.write(test.stderr);
  process.exitCode = test.status === 0 ? 0 : 1;
  assert.equal(hash(await readFile(resolve(sandbox,'schema-owner.sql'))),hash(supplied));
  console.log('PASS supplied export unchanged; no source connection during resumed execution');
  await writeFile(resolve(sandbox,'validation-summary.json'),JSON.stringify({identity,schemaEquivalent:true,
    reference:'operator-supplied schema-owner.sql',sourceConnections:0,integrationExitCode:test.status,retained:true},null,2));
} catch (e) {
  console.error(`STOP controlled execution at ${stage}; ${e.code ?? e.stage ?? 'assertion/subprocess'}; no cleanup.`);
  for (const line of String(e.stack??'').split('\n').slice(1)) if (/^\s+at /.test(line)) console.error(line);
  process.exitCode=1;
}
