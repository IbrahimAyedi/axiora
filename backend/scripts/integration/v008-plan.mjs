// PREPARATION ONLY. No pool, credentials, psql, provisioning or execution path.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { resolve } from 'node:path';
const workspace = fileURLToPath(new URL('../../../', import.meta.url));
const migrationPath = resolve(workspace, 'MIGRATION-V008-IDEMPOTENCY.sql');
const historyPath = resolve(workspace, 'docs/migration/sql/manifest.json');
export async function prepareV008Driver(target) {
  assert.equal(target?.disposable, true, 'Disposable target required');
  assert.equal(target.host, '127.0.0.1');
  assert(Number.isInteger(target.port) && target.port > 55440 && target.port <= 65535, 'Protected or invalid port');
  assert.match(target.database, /^(?:axiora_disposable_it|axiora_disposable_[a-f0-9]{16})$/);
  assert.match(target.systemIdentifier, /^[0-9]{10,20}$/);
  assert.match(target.marker, /^[a-f0-9]{64}$/);
  const id = target.database.slice('axiora_disposable_'.length);
  const directory = (target.database === 'axiora_disposable_it' ? resolve(workspace, '.local/disposable/cluster') : resolve(workspace, '.local/disposable', id, 'cluster')).replaceAll('\\', '/');
  assert.equal(target.dataDirectory.replaceAll('\\', '/'), directory);
  const sql = await readFile(migrationPath, 'utf8');
  const history = JSON.parse(await readFile(historyPath, 'utf8'));
  assert.deepEqual(history.map(e => e.version), [1,2,3,4,5,6,7]);
  for (const entry of history) {
    assert.match(entry.filename, /^V00[1-7]__[A-Za-z_]+\.sql$/);
    assert.match(entry.sha256, /^[a-f0-9]{64}$/);
    const bytes = await readFile(resolve(historyPath, '..', entry.filename));
    assert.equal(createHash('sha256').update(bytes).digest('hex'), entry.sha256, 'Historical migration changed');
  }
  const checksum = createHash('sha256').update(sql).digest('hex');
  const literal = v => "'" + v.replaceAll("'", "''") + "'";
  const checks = history.map(e => `IF NOT EXISTS (SELECT 1 FROM axiora.schema_migrations WHERE version=${e.version} AND filename=${literal(e.filename)} AND sha256=${literal(e.sha256)}) THEN RAISE EXCEPTION 'History mismatch'; END IF;`).join('\n');
  return { checksum, sql: `\\set ON_ERROR_STOP on
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SELECT pg_advisory_xact_lock(170008, ${target.port});
DO $$ BEGIN
 IF current_database() <> ${literal(target.database)} OR current_user <> 'axiora_owner'
 OR inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet OR inet_server_port() IS DISTINCT FROM ${target.port}
 OR current_setting('server_version_num')::int NOT BETWEEN 170000 AND 179999
 OR current_setting('session_replication_role') <> 'origin'
 OR replace(current_setting('data_directory'),chr(92),'/') <> ${literal(directory)}
 OR (SELECT system_identifier::text FROM pg_control_system()) <> ${literal(target.systemIdentifier)}
 OR (SELECT marker FROM axiora_it.identity) IS DISTINCT FROM ${literal(target.marker)} THEN
 RAISE EXCEPTION 'Disposable physical/SQL identity mismatch'; END IF;
 IF (SELECT count(*) FROM axiora.schema_migrations) <> 7 THEN
 RAISE EXCEPTION 'Expected V001-V007 only; already recorded V008 or unexpected history, no replay'; END IF;
 ${checks}
 IF to_regclass('axiora.constat_response_idempotency') IS NOT NULL THEN
 RAISE EXCEPTION 'Unjournaled/divergent idempotency table; no adoption or repair'; END IF;
 IF (SELECT pg_get_userbyid(nspowner) FROM pg_namespace WHERE nspname='axiora') <> 'axiora_owner'
 OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname IN ('axiora_app','axiora_auth') AND (rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls))
 OR (SELECT count(*) FROM pg_roles WHERE rolname IN ('axiora_owner','axiora_app','axiora_auth')) <> 3
 OR pg_has_role('axiora_app','axiora_owner','MEMBER') OR pg_has_role('axiora_auth','axiora_owner','MEMBER')
 OR pg_has_role('axiora_auth','axiora_app','MEMBER') THEN
 RAISE EXCEPTION 'Unsafe ownership/roles'; END IF;
END $$;
${sql}
DO $$ BEGIN
 IF NOT has_table_privilege('axiora_app','axiora.constat_response_idempotency','SELECT')
 OR NOT has_table_privilege('axiora_app','axiora.constat_response_idempotency','INSERT')
 OR has_any_column_privilege('axiora_auth','axiora.constat_response_idempotency','SELECT,INSERT,UPDATE,REFERENCES')
 OR has_table_privilege('axiora_auth','axiora.constat_response_idempotency','DELETE,TRUNCATE,TRIGGER')
 OR has_table_privilege('axiora_app','axiora.constat_response_idempotency','UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN
 RAISE EXCEPTION 'V008 ACL mismatch'; END IF;
END $$;
INSERT INTO axiora.schema_migrations(version,filename,sha256) VALUES (8,'MIGRATION-V008-IDEMPOTENCY.sql','${checksum}');
SET CONSTRAINTS ALL IMMEDIATE;
COMMIT;
` };
}
if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  throw new Error('BLOCKED: preparation API only. A disposable environment and execution approval are required; no cluster will be contacted.');
}
