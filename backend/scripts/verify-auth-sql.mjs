// Plans the actual service statements on PostgreSQL, NEVER executes their DML.
// EXPLAIN without ANALYZE; transaction is READ ONLY; only axiora_auth is used.
import { randomUUID } from 'node:crypto';
import { createAuthService } from '../dist/auth.js';
import { loadConfig } from '../dist/config.js';
import { createPools, closePools } from '../dist/db.js';

let pools;
let client;
try {
  const uid = randomUUID();
  const email = 'synthetic-sql-plan@example.invalid';
  const statements = [];
  let credential;
  const fake = {
    release() {},
    async query(text, values) {
      if (/^(BEGIN|COMMIT|ROLLBACK)$/.test(text)) return { rows: [], rowCount: null };
      statements.push({ text, values });
      if (text.includes('INSERT INTO axiora.users')) {
        return { rows: [{ uid, email, email_normalized: email, role: 'user' }], rowCount: 1 };
      }
      if (text.includes('INSERT INTO axiora.auth_credentials')) credential = values[1];
      if (text.includes('JOIN axiora.auth_credentials')) {
        return { rows: [{ uid, email, email_normalized: email, role: 'user',
          account_status: 'active', auth_version: 1, password_hash: credential }], rowCount: 1 };
      }
      return { rows: [], rowCount: 1 };
    }
  };
  // This service is connected ONLY to the in-memory capture client above.
  const service = createAuthService({ connect: async () => fake });
  const password = randomUUID();
  await service.register(email, password);
  const result = await service.login(email, password);
  await service.me(result.token).catch(() => {});
  await service.logout(result.token);
  if (statements.length !== 6) throw new Error('Unexpected statement coverage');

  pools = createPools(loadConfig());
  client = await pools.auth.connect();
  await client.query('BEGIN READ ONLY');
  const identity = await client.query(`SELECT current_user = 'axiora_auth' AS ok,
    current_setting('transaction_read_only') = 'on' AS readonly`);
  if (!identity.rows[0].ok || !identity.rows[0].readonly) throw new Error();
  const acl = await client.query(`SELECT
    NOT has_column_privilege(current_user,'axiora.users','role','INSERT')
    AND NOT has_column_privilege(current_user,'axiora.users','role','UPDATE')
    AND NOT pg_has_role(current_user,'axiora_owner','MEMBER') AS safe,
    (SELECT column_default = '''user''::text' FROM information_schema.columns
     WHERE table_schema='axiora' AND table_name='users' AND column_name='role') AS normal_default`);
  if (!acl.rows[0].safe || !acl.rows[0].normal_default) throw new Error();
  for (const {text, values} of statements) {
    if (!/^\s*(INSERT INTO|SELECT|UPDATE)\s/.test(text) || text.includes(';')) throw new Error();
    await client.query(`EXPLAIN (FORMAT JSON) ${text}`, values);
  }
  // Prove PostgreSQL itself detects the original defect on the exact INSERT.
  await client.query('SAVEPOINT arity_regression');
  let detected = false;
  try {
    await client.query(`EXPLAIN (FORMAT JSON) ${statements[0].text}`,
      [...statements[0].values, email]);
  } catch (error) { detected = error.code === '08P01'; }
  await client.query('ROLLBACK TO SAVEPOINT arity_regression');
  if (!detected) throw new Error('Regression guard failed');
  await client.query('ROLLBACK');
  console.log('PASS: 6 actual SQL statements planned read-only as axiora_auth; original 08P01 detected. No DML executed.');
} catch (error) {
  if (client) await client.query('ROLLBACK').catch(() => {});
  console.error(`FAILED: read-only SQL validation (${typeof error.code === 'string' ? error.code : 'internal'}); details suppressed.`);
  process.exitCode = 1;
} finally {
  client?.release();
  if (pools) await closePools(pools);
}
