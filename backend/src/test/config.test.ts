import assert from 'node:assert/strict';
import test from 'node:test';
import { loadConfig } from '../config.js';

const validEnv = {
  DB_APP_PASSWORD: 'app-test-secret',
  DB_AUTH_PASSWORD: 'auth-test-secret'
};

test('validates the fixed local database target', () => {
  const config = loadConfig(validEnv);
  assert.equal(config.database.host, '127.0.0.1');
  assert.equal(config.database.port, 5432);
  assert.equal(config.database.name, 'DBAXIORA');
});

test('rejects unsafe database targets', () => {
  assert.throws(
    () => loadConfig({ ...validEnv, DB_HOST: 'remote.example.test' }),
    /Unsafe database target/
  );
  assert.throws(
    () => loadConfig({ ...validEnv, DB_PORT: '5433' }),
    /Unsafe database target/
  );
  assert.throws(
    () => loadConfig({ ...validEnv, DB_NAME: 'other_database' }),
    /Unsafe database target/
  );
});

test('rejects a non-local server bind address', () => {
  assert.throws(
    () => loadConfig({ ...validEnv, HOST: '0.0.0.0' }),
    /Unsafe server bind address/
  );
});

test('requires both local role credentials', () => {
  assert.throws(() => loadConfig({ DB_APP_PASSWORD: 'only-app' }), /DB_AUTH_PASSWORD/);
});
