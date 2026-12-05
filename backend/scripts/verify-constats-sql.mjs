// EXPLAIN without ANALYZE in a READ ONLY transaction. Never execute captured DML.
import { createConstatService, mainFields, partyFields } from '../dist/constats.js';
import { DraftDatabase } from '../dist/test/constat-fixture.js';
import { loadConfig } from '../dist/config.js';
import { createPools, closePools } from '../dist/db.js';

let pools;
let client;
try {
  // Capture the real service SQL using an isolated in-memory boundary.
  const fake = new DraftDatabase();
  const service = createConstatService(fake);
  const main = Object.fromEntries(Object.keys(mainFields).map(key => [key,
    key === 'accident_at' ? '2026-01-01T00:00:00Z' : ['latitude', 'longitude'].includes(key) ? 0 : 'synthetic']));
  const party = Object.fromEntries(Object.keys(partyFields).map(key => [key,
    key === 'signature' ? [] : key.includes('impact_') ? 0
      : key.includes('date') || key.startsWith('insurance_valid_') ? '2026-01-01' : 'synthetic']));
  const payload = { ...main, official_form: { has_injuries: false, has_other_material_damage: false,
    sketch: [], party_a: party, party_b: party } };
  const draft = await service.create('synthetic-owner-no-database-row', payload);
  await service.patch('synthetic-owner-no-database-row', draft.id, payload);
  await service.get('synthetic-owner-no-database-row', draft.id);
  await service.list('synthetic-owner-no-database-row', 50, 0);
  const statements = [...new Map(fake.queries.filter(q => !/^(BEGIN|COMMIT|ROLLBACK)/.test(q.text))
    .map(q => [q.text, q])).values()];
  pools = createPools(loadConfig());
  client = await pools.app.connect();
  await client.query('BEGIN READ ONLY');
  await client.query("SET LOCAL statement_timeout = '10s'");
  const identity = await client.query(`SELECT current_user = 'axiora_app' AS runtime,
    current_setting('transaction_read_only') = 'on' AS readonly,
    NOT pg_has_role(current_user,'axiora_owner','MEMBER') AS isolated,
    NOT has_column_privilege(current_user,'axiora.users','role','UPDATE') AS safe`);
  if (!Object.values(identity.rows[0]).every(value => value === true)) throw new Error('Unsafe role');
  const acl = await client.query(`SELECT bool_and(has_table_privilege(current_user, name, privilege)) AS ok
    FROM (VALUES ('axiora.constats',ARRAY['SELECT','INSERT','UPDATE']), ('axiora.constat_parties',ARRAY['SELECT','INSERT']),
      ('axiora.constat_revisions',ARRAY['SELECT','INSERT']), ('axiora.official_forms',ARRAY['SELECT','INSERT','UPDATE']),
      ('axiora.official_form_parties',ARRAY['SELECT','INSERT','UPDATE']), ('axiora.constat_admin_decisions',ARRAY['SELECT'])) AS t(name,privileges)
    CROSS JOIN LATERAL unnest(privileges) AS p(privilege)`);
  if (!acl.rows[0].ok) throw new Error('Missing ACL');
  for (const { text, values } of statements) {
    if (!/^(INSERT INTO|SELECT|UPDATE)\s/.test(text) || text.includes(';')) throw new Error('Unexpected statement');
    await client.query(`EXPLAIN (FORMAT JSON) ${text}`, values);
  }
  await client.query('ROLLBACK');
  console.log(`PASS: ${statements.length} distinct actual SQL statements planned read-only as axiora_app; ACL checks passed. No DML executed.`);
} catch (error) {
  if (client) await client.query('ROLLBACK').catch(() => {});
  console.error(`FAILED: read-only constat SQL validation (${typeof error.code === 'string' ? error.code : 'internal'}); details suppressed.`);
  process.exitCode = 1;
} finally {
  client?.release();
  if (pools) await closePools(pools);
}
