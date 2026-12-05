import assert from 'node:assert/strict';
import { readFile, realpath } from 'node:fs/promises';
import { resolve } from 'node:path';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

export const root = fileURLToPath(new URL('../../../', import.meta.url));
export const sandbox = resolve(root, '.local/flutter-e2e');
export const cluster = resolve(sandbox, 'cluster');
export const target = Object.freeze({ host: '127.0.0.1', port: 55440, database: 'axiora_flutter_e2e' });
export const schemaHash = '1fc331412e10b4f62738f674307b08079ec97d4288a3f49887c30341a6f43d0b';
export const hash = value => createHash('sha256').update(value).digest('hex');
export const environment = () => {
  const env = { ...process.env };
  for (const k of Object.keys(env)) if (/^PG/i.test(k) || k === 'DATABASE_URL' || k.startsWith('AXIORA_IT_')) delete env[k];
  return env;
};
export async function checkFiles() {
  assert.equal(await realpath(resolve(root, '.local')), resolve(root, '.local'));
  assert.equal(await realpath(sandbox), sandbox);
  assert.equal(await realpath(cluster), cluster);
  const m = JSON.parse(await readFile(resolve(sandbox, 'manifest.json'), 'utf8'));
  assert.equal(m.format, 1);
  assert.deepEqual(m.target, target);
  assert.equal(m.dataDirectory, cluster);
  assert.match(m.systemIdentifier, /^\d{15,25}$/);
  assert.match(m.marker, /^[0-9a-f]{64}$/);
  assert.equal(m.schemaSha256, schemaHash);
  assert.equal(hash(await readFile(resolve(sandbox, 'schema-only.sql'))), schemaHash);
  assert.equal((await readFile(resolve(cluster, 'AXIORA_E2E_MARKER'), 'utf8')).trim(), m.marker);
  const migrations = JSON.parse((await readFile(new URL('../integration/migration-hashes.json', import.meta.url), 'utf8')).replace(/^\uFEFF/, ''));
  assert.equal(migrations.length, 7);
  for (const x of migrations) assert.equal(hash(await readFile(resolve(root, 'docs/migration/sql', x.file))), x.sha256);
  return m;
}
export async function credentials() {
  const env = environment();
  // Windows PowerShell must resolve its own security module, including when launched from PowerShell 7.
  for (const key of Object.keys(env)) if (key.toUpperCase() === 'PSMODULEPATH') delete env[key];
  const r = spawnSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
    '$s=ConvertTo-SecureString ([Console]::In.ReadToEnd().Trim()) -ErrorAction Stop; [System.Net.NetworkCredential]::new([string]::Empty,$s).Password'],
  { input: await readFile(resolve(sandbox, 'credentials.dpapi'), 'utf8'), encoding: 'utf8', windowsHide: true, env });
  assert.equal(r.status, 0, 'Local credentials unavailable');
  return JSON.parse(r.stdout);
}
export async function verifyPhysical(c, database, systemIdentifier) {
  const { rows: [r] } = await c.query(`SELECT current_database() db, current_user role,
    host(inet_server_addr()) host, inet_server_port() port, current_setting('data_directory') directory,
    current_setting('server_version') version, current_setting('session_replication_role') replication,
    system_identifier::text id FROM pg_control_system()`);
  assert.equal(r.db, database); assert.equal(r.host, target.host); assert.equal(r.port, target.port);
  assert.equal(r.role, 'axiora_e2e_operator'); assert.equal(r.version, '17.11');
  assert.equal(r.replication, 'origin'); assert.equal(resolve(r.directory), cluster);
  assert.equal(await realpath(cluster), cluster);
  if (systemIdentifier) assert.equal(r.id, systemIdentifier);
  return r;
}
export function guard(raw, role, manifest, operator) {
  return { async connect() {
    const c = await raw.connect();
    let failed = false;
    async function verify() {
      await checkFiles();
      if (operator) await operator.query('SELECT 1');
      else await verifyPhysical(c, target.database, manifest.systemIdentifier);
      const { rows: [r] } = await c.query(`SELECT current_database() db, current_user role,
        host(inet_server_addr()) host, inet_server_port() port, current_setting('session_replication_role') replication`);
      assert.deepEqual(r, { db: target.database, role, host: target.host, port: target.port, replication: 'origin' });
      assert.deepEqual((await c.query('SELECT marker FROM axiora_e2e.identity')).rows, [{ marker: manifest.marker }]);
    }
    try { await verify(); } catch (e) { c.release(true); throw e; }
    return { release: e => c.release(e), async query(sql, values) {
      if (failed) {
        assert.equal(sql.trim().toUpperCase(), 'ROLLBACK');
        if (operator) await operator.query('SELECT 1');
        else { // Physical identity on a separate connection while this transaction is aborted.
          const probe = await raw.connect();
          try { await verifyPhysical(probe, target.database, manifest.systemIdentifier); } finally { probe.release(); }
        }
        const r = await c.query(sql, values); failed = false; await verify(); return r;
      }
      await verify();
      try { return await c.query(sql, values); } catch (e) { failed = true; throw e; }
    } };
  }, async query(sql, values) {
    const c = await this.connect();
    try { return await c.query(sql, values); } finally { c.release(); }
  } };
}
