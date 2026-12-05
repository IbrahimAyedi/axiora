import test from 'node:test';
import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { approval, sandbox, target, validateManifest, verifyConnection, guardedPool } from './safety.mjs';

const manifest = { format: 1, target, dataDirectory: resolve(sandbox, 'cluster'),
  systemIdentifier: '1234567890123456789', marker: 'a'.repeat(64), schemaSha256: 'b'.repeat(64) };
const env = { AXIORA_IT_APPROVAL: approval, AXIORA_IT_OPERATOR_PASSWORD: 'x'.repeat(20),
  AXIORA_IT_APP_PASSWORD: 'y'.repeat(20), AXIORA_IT_AUTH_PASSWORD: 'z'.repeat(20) };
test('isolated execution requires explicit approval and exact fixed endpoint', () => {
  assert.equal(validateManifest(manifest, ['--execute-isolated'], env), manifest);
  for (const patch of [{ database: 'DBAXIORA' }, { port: 5432 }, { host: 'localhost' }, { host: 'remote.invalid' }]) {
    assert.throws(() => validateManifest({ ...manifest, target: { ...target, ...patch } }, ['--execute-isolated'], env));
  }
  assert.throws(() => validateManifest(manifest, [], env));
  assert.throws(() => validateManifest(manifest, ['--execute-isolated'], {}));
  assert.throws(() => validateManifest(manifest, ['--execute-isolated'], { ...env, PGOPTIONS: '-c session_replication_role=replica' }));
  assert.throws(() => validateManifest({ ...manifest, dataDirectory: 'C:/production' }, ['--execute-isolated'], env));
});
test('wrong database, role, server, marker or cluster fail before business queries', async () => {
  const valid = { db: target.database, role: 'axiora_app', host: target.host, port: target.port, version: 170011, replication: 'origin' };
  await verifyConnection({ query: async sql => ({ rows: [sql.includes('current_database') ? valid : { marker: manifest.marker }] }) }, 'axiora_app', manifest);
  for (const patch of [{ db: 'DBAXIORA' }, { role: 'postgres' }, { host: '::1' }, { port: 5432 }, { version: 160000 }, { replication: 'replica' }]) {
    await assert.rejects(verifyConnection({ query: async () => ({ rows: [{ ...valid, ...patch }] }) }, 'axiora_app', manifest));
  }
  await assert.rejects(verifyConnection({ query: async sql => ({ rows: [sql.includes('current_database') ? valid : { marker: 'wrong' }] }) }, 'axiora_app', manifest));
  await assert.rejects(verifyConnection({ query: async sql => ({ rows: [sql.includes('current_database')
    ? { ...valid, role: 'axiora_it_operator' } : sql.includes('SELECT marker')
      ? { marker: manifest.marker } : { directory: manifest.dataDirectory, id: 'wrong' }] }) }, 'axiora_it_operator', manifest, true));
});
test('each runtime checkout fails closed and discards foreign connection', async () => {
  let discarded = false;
  const pool = guardedPool({ connect: async () => ({
    query: async () => ({ rows: [{ db: 'DBAXIORA' }] }), release: value => { discarded = value; }
  }) }, 'axiora_app', manifest);
  await assert.rejects(pool.query('INSERT MUST NEVER RUN'));
  assert.equal(discarded, true);
});

test('identity is checked again before every statement and only rollback follows a SQL error', async () => {
  let foreign = false;
  const executed = [];
  const valid = { db: target.database, role: 'axiora_app', host: target.host, port: target.port, version: 170011, replication: 'origin' };
  const pool = guardedPool({ connect: async () => ({ release() {}, async query(sql) {
    if (sql.includes('current_database')) return {rows:[{...valid, db:foreign?'DBAXIORA':target.database}]};
    if (sql.includes('SELECT marker')) return {rows:[{marker:manifest.marker}]};
    executed.push(sql);
    if (sql === 'FAULT') throw Object.assign(new Error('synthetic'),{code:'23514'});
    return {rows:[]};
  } }) }, 'axiora_app',manifest);
  const c = await pool.connect();
  await assert.rejects(c.query('FAULT'));
  await assert.rejects(c.query('WRITE'));
  await c.query('ROLLBACK');
  foreign = true;
  await assert.rejects(c.query('WRITE'));
  assert.deepEqual(executed,['FAULT','ROLLBACK']);
  c.release();
});

test('physical preflight failure blocks runtime SQL before execution', async () => {
  const executed = [];
  let physicalChecks = 0;
  const valid = { db: target.database, role: 'axiora_app', host: target.host, port: target.port, version: 170011, replication: 'origin' };
  const pool = guardedPool({ connect: async () => ({ release() {}, async query(sql) {
    if (sql.includes('current_database')) return {rows:[valid]};
    if (sql.includes('SELECT marker')) return {rows:[{marker:manifest.marker}]};
    executed.push(sql); return {rows:[]};
  } }) }, 'axiora_app', manifest, false, async () => { physicalChecks++; throw new Error('physical mismatch'); });
  await assert.rejects(pool.query('BUSINESS SQL'));
  assert.equal(physicalChecks,1); assert.deepEqual(executed,[]);
});
