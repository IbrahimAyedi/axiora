// One-shot provisioning for a new local E2E cluster. Never resets or resumes.
import assert from 'node:assert/strict';
import { mkdir, readFile, writeFile, realpath, stat } from 'node:fs/promises';
import { resolve } from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { createServer } from 'node:net';
import { Client } from 'pg';
import { root, sandbox, cluster, target, schemaHash, hash, environment, verifyPhysical } from './flutter-e2e-safety.mjs';

const bin = 'C:/Program Files/PostgreSQL/17/bin/';
const env = environment();
// This child uses Windows PowerShell even when the parent shell is PowerShell 7.
for (const key of Object.keys(env)) if (key.toUpperCase() === 'PSMODULEPATH') delete env[key];
const run = (exe, args, extra = {}, input) => {
  const r = spawnSync(exe, args, { env: { ...env, ...extra }, input, encoding: 'utf8', windowsHide: true,
    timeout: 60000, maxBuffer: 8 * 1024 * 1024 });
  assert.equal(r.status, 0, 'Controlled subprocess failed');
  return r.stdout;
};
let stage = 'preflight';
let client;
try {
  assert.deepEqual(process.argv.slice(2), ['--authorized-create-flutter-e2e']);
  assert.equal(await realpath(resolve(root, '.local')), resolve(root, '.local'));
  await assert.rejects(stat(sandbox), e => e.code === 'ENOENT');
  for (const port of [target.port, 3302]) await new Promise((ok, no) => {
    const s = createServer(); s.once('error', no); s.listen(port, target.host, () => s.close(ok));
  });
  assert.match(run(bin + 'postgres.exe', ['--version']), /^postgres \(PostgreSQL\) 17\.11\s*$/);
  const source = resolve(root, 'backend/scripts/dev/flutter-e2e-schema-v007.sql');
  assert.equal(await realpath(source), source);
  const schema = await readFile(source);
  assert.equal(hash(schema), schemaHash);
  const sql = schema.toString('utf8');
  assert.match(sql, /-- Dumped from database version 17\.11/);
  assert.match(sql, /-- PostgreSQL database dump complete/);
  assert.ok(!/^\s*(?:COPY |INSERT INTO |CREATE DATABASE |DROP |ALTER SYSTEM )/mi.test(sql));
  assert.ok(!/^\\(?!restrict\b|unrestrict\b)/m.test(sql));
  const migrations = JSON.parse((await readFile(new URL('../integration/migration-hashes.json', import.meta.url), 'utf8')).replace(/^\uFEFF/, ''));
  assert.equal(migrations.length, 7);
  for (const x of migrations) assert.equal(hash(await readFile(resolve(root, 'docs/migration/sql', x.file))), x.sha256);
  console.log('PASS PostgreSQL 17.11, free ports, reviewed export and migration hashes; no source DB connection');
  stage = 'local DPAPI credentials';
  await mkdir(sandbox);
  assert.equal(await realpath(sandbox), sandbox);
  await writeFile(resolve(sandbox, 'schema-only.sql'), schema, { flag: 'wx' });
  const secrets = Object.fromEntries(['operator', 'app', 'auth'].map(k => [k, randomBytes(32).toString('base64url')]));
  const encrypted = run('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
    '$v=[Console]::In.ReadToEnd(); ConvertTo-SecureString -String $v -AsPlainText -Force | ConvertFrom-SecureString'], {}, JSON.stringify(secrets));
  await writeFile(resolve(sandbox, 'credentials.dpapi'), encrypted, { flag: 'wx' });
  stage = 'initdb';
  const pipe = '\\\\.\\pipe\\axiora-e2e-' + randomBytes(16).toString('hex');
  const server = createServer(s => { s.on('error', () => {}); s.end(secrets.operator + '\n'); });
  await new Promise((ok, no) => { server.once('error', no); server.listen(pipe, ok); });
  try {
    await new Promise((ok, no) => {
      const p = spawn(bin + 'initdb.exe', ['-D', cluster, '-U', 'axiora_e2e_operator', '--encoding=UTF8', '--locale=C',
        '--auth-host=scram-sha-256', '--auth-local=scram-sha-256', '--no-clean', '--pwfile=' + pipe],
      { env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
      p.stdout.resume(); p.stderr.resume(); p.once('error', no); p.once('close', code => code === 0 ? ok() : no(new Error('initdb failed')));
    });
  } finally { server.close(); }
  // Persistent loopback-only configuration, including safe credential statement logging.
  await writeFile(resolve(cluster, 'postgresql.auto.conf'),
    "listen_addresses = '127.0.0.1'\nport = 55440\npassword_encryption = 'scram-sha-256'\nlog_statement = 'none'\nlog_min_error_statement = 'panic'\nlog_min_messages = 'panic'\n", { flag: 'a' });
  stage = 'start';
  run(bin + 'pg_ctl.exe', ['-D', cluster, '-l', resolve(sandbox, 'postgres.log'), '-w', 'start']);
  client = new Client({ ...target, database: 'postgres', user: 'axiora_e2e_operator', password: secrets.operator,
    connectionTimeoutMillis: 3000 });
  await client.connect();
  const identity = await verifyPhysical(client, 'postgres');
  async function query(sql, values, database = 'postgres') {
    await verifyPhysical(client, database, identity.id);
    return client.query(sql, values);
  }
  stage = 'dedicated roles and database';
  await query('CREATE ROLE axiora_owner NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS');
  for (const role of ['app', 'auth']) {
    assert.match(secrets[role], /^[A-Za-z0-9_-]{40,}$/);
    await query(`CREATE ROLE axiora_${role} LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD '${secrets[role]}'`);
  }
  await query('CREATE DATABASE axiora_flutter_e2e OWNER axiora_owner');
  await query('REVOKE ALL ON DATABASE axiora_flutter_e2e FROM PUBLIC');
  await query('GRANT CONNECT ON DATABASE axiora_flutter_e2e TO axiora_app,axiora_auth,axiora_e2e_operator');
  await client.end();
  client = new Client({ ...target, user: 'axiora_e2e_operator', password: secrets.operator, connectionTimeoutMillis: 3000 });
  await client.connect();
  stage = 'schema-only restoration';
  // One pinned, physically verified connection; only remove pg_dump psql restriction directives.
  await query(sql.replace(/^\\(?:un)?restrict[^\r\n]*/gm, ''), undefined, target.database);
  await verifyPhysical(client, target.database, identity.id);
  const restored = run(bin + 'pg_dump.exe', ['-w', '-h', target.host, '-p', String(target.port), '-U', 'axiora_e2e_operator',
    '-d', target.database, '--schema-only', '--schema=axiora', '--format=plain'], { PGPASSWORD: secrets.operator });
  const normalize = x => x.replace(/\\(?:un)?restrict[^\r\n]*/g, '').replace(/^--.*$/gm, '').replace(/\r/g, '').trim();
  assert.equal(normalize(restored), normalize(sql), 'Exact schema, ACL, function and trigger equivalence');
  await writeFile(resolve(sandbox, 'schema-restored.sql'), restored, { flag: 'wx' });
  stage = 'empty application tables and security';
  const tables = await query("SELECT tablename FROM pg_tables WHERE schemaname='axiora' ORDER BY tablename", undefined, target.database);
  for (const { tablename } of tables.rows) {
    assert.match(tablename, /^[a-z_]+$/);
    const result = await query(`SELECT count(*)::int n FROM axiora."${tablename}"`, undefined, target.database);
    assert.equal(result.rows[0].n, 0);
  }
  const roles = await query(`SELECT rolname, rolsuper, rolcreatedb, rolcreaterole, rolreplication, rolbypassrls,
    rolpassword LIKE 'SCRAM-SHA-256$%' AS scram FROM pg_authid WHERE rolname IN ('axiora_app','axiora_auth') ORDER BY rolname`, undefined, target.database);
  assert.equal(roles.rows.length, 2);
  for (const r of roles.rows) { assert.equal(r.scram, true); for (const k of ['rolsuper','rolcreatedb','rolcreaterole','rolreplication','rolbypassrls']) assert.equal(r[k], false); }
  const hba = await query('SELECT auth_method FROM pg_hba_file_rules WHERE error IS NULL', undefined, target.database);
  assert.ok(hba.rows.length > 0 && hba.rows.every(r => r.auth_method === 'scram-sha-256'));

  stage = 'current migrations and reference data';
  const additions = [
    'MIGRATION-V008-IDEMPOTENCY.sql',
    'MIGRATION-V009-CONTRACT-IDENTITY.sql',
    'MIGRATION-V010-CONTRACT-REPLACEMENT-FK.sql',
    'docs/migration/sql/V011__repair_circumstances.sql'
  ];
  await query('BEGIN', undefined, target.database);
  try {
    await client.query('SET LOCAL ROLE axiora_owner');
    for (const [index, migration] of migrations.entries()) {
      await client.query('INSERT INTO axiora.schema_migrations(version,filename,sha256) VALUES($1,$2,$3)',
        [index + 1, migration.file, migration.sha256]);
    }
    for (const [index, path] of additions.entries()) {
      const migration = await readFile(resolve(root, path));
      await client.query(migration.toString('utf8'));
      await client.query('INSERT INTO axiora.schema_migrations(version,filename,sha256) VALUES($1,$2,$3)',
        [index + 8, path.split('/').at(-1), hash(migration)]);
    }
    await client.query('COMMIT');
  } catch (error) {
    await client.query('ROLLBACK');
    throw error;
  }

  stage = 'identity marker';
  const marker = randomBytes(32).toString('hex');
  await query(`CREATE SCHEMA axiora_e2e AUTHORIZATION axiora_e2e_operator;
    REVOKE ALL ON SCHEMA axiora_e2e FROM PUBLIC;
    CREATE TABLE axiora_e2e.identity(marker text PRIMARY KEY CHECK(marker ~ '^[0-9a-f]{64}$'));
    REVOKE ALL ON axiora_e2e.identity FROM PUBLIC;
    GRANT USAGE ON SCHEMA axiora_e2e TO axiora_app,axiora_auth;
    GRANT SELECT ON axiora_e2e.identity TO axiora_app,axiora_auth`, undefined, target.database);
  await query('INSERT INTO axiora_e2e.identity(marker) VALUES($1)', [marker], target.database);
  await writeFile(resolve(cluster, 'AXIORA_E2E_MARKER'), marker + '\n', { flag: 'wx' });
  await writeFile(resolve(sandbox, 'manifest.json'), JSON.stringify({ format: 1, target, dataDirectory: cluster,
    systemIdentifier: identity.id, marker, schemaSha256: schemaHash }, null, 2), { flag: 'wx' });
  await writeFile(resolve(sandbox, 'validation.json'), JSON.stringify({ version: '17.11', target,
    baselineSchemaEquivalent: true, emptyBaselineTables: tables.rows.length, migrations: 11, runtimeRolesSCRAM: true,
    sourceConnections: 0, accountsCreated: 0, cleanup: false }, null, 2), { flag: 'wx' });
  assert.equal(hash(await readFile(source)), schemaHash);
  console.log('PASS dedicated cluster identity, V001–V011, standard reference values and SCRAM roles. No historical data copied.');
} catch {
  console.error(`STOP provisioning at ${stage}; private details suppressed; all files and cluster retained, no cleanup`);
  process.exitCode = 1;
} finally { if (client) await client.end().catch(() => {}); }
