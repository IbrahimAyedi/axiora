// Read-only launcher preflight. Reuse the established E2E guards and DPAPI loader.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { resolve } from 'node:path';
import { Pool } from 'pg';
import { checkFiles, credentials, guard, target, cluster, environment } from './flutter-e2e-safety.mjs';

let stage = 'files';
let raw;
try {
  const mode = process.argv[2];
  assert.ok(['--files', '--database'].includes(mode));
  const manifest = await checkFiles();
  const bin = process.argv[3];
  assert.ok(bin);
  function pg(command, args) {
    const r = spawnSync(resolve(bin, command + '.exe'), args, {
      encoding: 'utf8', windowsHide: true, env: { ...environment(), LC_ALL: 'C' }, timeout: 10000,
    });
    assert.equal(r.status, 0);
    return r.stdout.trim();
  }
  stage = 'offline-physical-identity';
  const control = pg('pg_controldata', [cluster]);
  assert.equal(control.match(/^Database system identifier:\s*(\d+)\s*$/m)?.[1], manifest.systemIdentifier);
  assert.equal(pg('postgres', ['-D', cluster, '-C', 'port']), '55440');
  assert.equal(pg('postgres', ['-D', cluster, '-C', 'listen_addresses']), '127.0.0.1');
  assert.equal(resolve(pg('postgres', ['-D', cluster, '-C', 'data_directory'])), cluster);
  if (mode === '--database') {
    stage = 'dpapi-and-live-database-identity';
    const secrets = await credentials();
    raw = new Pool({ ...target, user: 'axiora_e2e_operator', password: secrets.operator,
      ssl: false, max: 1, connectionTimeoutMillis: 3000, statement_timeout: 5000,
      options: '-c default_transaction_read_only=on', application_name: 'axiora-launcher-readonly' });
    const db = guard(raw, 'axiora_e2e_operator', manifest);
    await db.query('SELECT 1');
  }
  console.log(JSON.stringify({ status: 'READY', mode, database: target.database, port: target.port,
    dataDirectory: cluster, systemIdentifier: manifest.systemIdentifier }));
} catch {
  console.error('BLOCKED: E2E verification failed at ' + stage + '; private details suppressed.');
  process.exitCode = 1;
} finally {
  if (raw) await raw.end();
}
