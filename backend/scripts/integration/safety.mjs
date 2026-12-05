import assert from 'node:assert/strict';
import { readFile, realpath } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

export const root = fileURLToPath(new URL('../../../', import.meta.url));
export const sandbox = resolve(root, '.local/constats-it');
export const target = Object.freeze({ host: '127.0.0.1', port: 55439, database: 'axiora_constats_it' });
export const approval = 'EXECUTE_ONLY_DISPOSABLE_AXIORA_CONSTATS_IT';

export function validateManifest(m, args, env) {
  assert.ok(!Object.keys(env).some(key => /^PG/i.test(key) || key === 'DATABASE_URL'),
    'Remove inherited PostgreSQL connection/session environment');
  assert.deepEqual(args, ['--execute-isolated'], 'Explicit isolated execution switch required');
  assert.equal(env.AXIORA_IT_APPROVAL, approval, 'Operator approval required');
  assert.equal(m.format, 1);
  assert.deepEqual(m.target, target, 'Fixed disposable target required');
  assert.equal(m.dataDirectory, resolve(sandbox, 'cluster'));
  assert.match(m.systemIdentifier, /^\d{15,25}$/);
  assert.match(m.marker, /^[0-9a-f]{64}$/);
  assert.match(m.schemaSha256, /^[0-9a-f]{64}$/);
  for (const key of ['AXIORA_IT_OPERATOR_PASSWORD', 'AXIORA_IT_APP_PASSWORD', 'AXIORA_IT_AUTH_PASSWORD']) {
    assert.ok(typeof env[key] === 'string' && env[key].length >= 20, 'Dedicated test credentials required');
  }
  // Never consume DB_*, DATABASE_URL, PG*, .env, or production configuration here.
  return m;
}

export async function loadManifest(args, env) {
  const m = validateManifest(JSON.parse(await readFile(resolve(sandbox, 'manifest.json'), 'utf8')), args, env);
  assert.equal(await realpath(sandbox), sandbox, 'No redirected sandbox');
  assert.equal(await realpath(m.dataDirectory), m.dataDirectory, 'No redirected cluster');
  assert.equal((await readFile(resolve(m.dataDirectory, 'AXIORA_IT_MARKER'), 'utf8')).trim(), m.marker);
  const schema = await readFile(resolve(sandbox, 'schema-only.sql'));
  assert.equal(createHash('sha256').update(schema).digest('hex'), m.schemaSha256);
  const migrations = JSON.parse((await readFile(new URL('./migration-hashes.json', import.meta.url), 'utf8')).replace(/^\uFEFF/, ''));
  assert.equal(migrations.length, 7);
  for (const migration of migrations) {
    assert.match(migration.file, /^V00[1-7]__[a-z_]+\.sql$/);
    const bytes = await readFile(resolve(root, 'docs/migration/sql', migration.file));
    assert.equal(createHash('sha256').update(bytes).digest('hex'), migration.sha256, 'Reviewed migration changed');
  }
  return m;
}

export async function verifyConnection(client, role, m, operator = false) {
  const { rows: [r] } = await client.query(`SELECT current_database() AS db, current_user AS role,
    host(inet_server_addr()) AS host, inet_server_port() AS port,
    current_setting('server_version_num')::int AS version,
    current_setting('session_replication_role') AS replication`);
  assert.deepEqual({ db: r.db, role: r.role, host: r.host, port: r.port },
    { db: target.database, role, host: target.host, port: target.port });
  assert.ok(r.version >= 170000 && r.version < 180000);
  assert.equal(r.replication, 'origin');
  const { rows: markers } = await client.query('SELECT marker FROM axiora_it.identity');
  assert.deepEqual(markers, [{ marker: m.marker }]);
  if (operator) {
    const { rows: [identity] } = await client.query(`SELECT current_setting('data_directory') AS directory,
      system_identifier::text AS id FROM pg_control_system()`);
    assert.equal(resolve(identity.directory), m.dataDirectory);
    assert.equal(identity.id, m.systemIdentifier);
  }
}

// Pin each client and recheck identity before every application/probe statement.
// An aborted transaction permits only ROLLBACK on that same pinned connection;
// PostgreSQL rejects identity SELECTs until rollback, so reverify immediately after it.
export function guardedPool(pool, role, manifest, operator = false, physicalCheck = async () => {}) {
  return { async connect() {
    const client = await pool.connect();
    try { await verifyConnection(client, role, manifest, operator); }
    catch (error) { client.release(true); throw error; }
    let failed = false;
    return { release: error => client.release(error), async query(sql, values) {
      // Runtime roles cannot call pg_control_system: verify physical identity through
      // the dedicated operator before each statement, including an aborted rollback.
      await physicalCheck();
      if (failed) {
        assert.equal(sql.trim().toUpperCase(), 'ROLLBACK', 'Only rollback allowed after SQL failure');
        const result = await client.query(sql, values);
        failed = false;
        await verifyConnection(client, role, manifest, operator);
        return result;
      }
      await verifyConnection(client, role, manifest, operator);
      try { return await client.query(sql, values); }
      catch (error) { failed = true; throw error; }
    } };
  }, async query(sql, values) {
    const client = await this.connect();
    try { return await client.query(sql, values); } finally { client.release(); }
  } };
}
