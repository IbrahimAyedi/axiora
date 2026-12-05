// Never starts a service, changes a role, migrates or writes business data.
import assert from 'node:assert/strict';
import { Pool } from 'pg';
import { checkFiles, credentials, verifyPhysical, target, cluster } from './flutter-e2e-safety.mjs';
import { physical, control } from '../integration/disposable-safety.mjs';
import { inspectCompatibility } from '../../dist/compatibility.js';
assert.deepEqual(process.argv.slice(2), ['--inspect-55440-readonly']);
let pool, client;
try {
  const manifest = await checkFiles(); await physical(cluster);
  assert.equal(control(cluster), manifest.systemIdentifier);
  const secret = await credentials();
  pool = new Pool({ ...target, user: 'axiora_e2e_operator', password: secret.operator,
    max: 1, ssl: false, connectionTimeoutMillis: 3000, statement_timeout: 5000,
    options: '-c default_transaction_read_only=on -c search_path=pg_catalog,public', application_name: 'axiora-migration-compatibility-readonly' });
  client = await pool.connect(); await client.query('BEGIN READ ONLY');
  await verifyPhysical(client, target.database, manifest.systemIdentifier);
  assert.equal((await client.query('SHOW transaction_read_only')).rows[0].transaction_read_only, 'on');
  assert.deepEqual((await client.query('SELECT marker FROM axiora_e2e.identity')).rows, [{ marker: manifest.marker }]);
  const result = await inspectCompatibility(client);
  await client.query('ROLLBACK'); console.log(JSON.stringify(result));
  if (!result.compatible) process.exitCode = 2;
} catch { console.error('Read-only compatibility unavailable; no database changes attempted.'); process.exitCode = 1; }
finally { client?.release(); await pool?.end(); }
