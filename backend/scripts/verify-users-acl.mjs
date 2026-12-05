// Catalog checks + EXPLAIN WITHOUT ANALYZE only. Never executes DDL/DML.
// Run from backend: node scripts/verify-users-acl.mjs --expect-v006|--expect-v007
import assert from 'node:assert/strict';
import { loadConfig } from '../dist/config.js';
import { createPools, closePools } from '../dist/db.js';

const mode = process.argv[2];
if (process.argv.length !== 3 || !['--expect-v006','--expect-v007'].includes(mode)) {
  throw new Error('Choose --expect-v006 (audit) or --expect-v007 (post-approval verification)');
}
const hardened = mode === '--expect-v007';
const secrets = ['auth_credentials','auth_sessions','auth_action_tokens','admin_mfa_factors','admin_mfa_recovery_codes'];
const pools = createPools(loadConfig());
let client;
let checks = 0;
try {
  for (const role of ['app','auth']) {
    client = await pools[role].connect();
    await client.query('BEGIN READ ONLY');
    await client.query("SET LOCAL statement_timeout = '10s'");
    const identity = (await client.query(`SELECT current_database() = 'DBAXIORA'
      AND current_user = $1 AND inet_server_addr() = '127.0.0.1'::inet
      AND inet_server_port() = 5432 AND current_setting('transaction_read_only') = 'on'
      AND current_setting('server_version_num')::integer BETWEEN 170000 AND 179999 AS ok`, [`axiora_${role}`])).rows[0];
    assert.equal(identity.ok, true); checks++;
    const boundary = (await client.query(`SELECT
      NOT EXISTS (SELECT 1 FROM pg_auth_members m WHERE m.member = current_user::regrole) AS isolated,
      NOT EXISTS (SELECT 1 FROM pg_class c CROSS JOIN LATERAL aclexplode(c.relacl) x
        WHERE c.oid = 'axiora.users'::regclass AND x.grantee = 0) AS no_public_table,
      NOT EXISTS (SELECT 1 FROM pg_attribute a CROSS JOIN LATERAL aclexplode(a.attacl) x
        WHERE a.attrelid = 'axiora.users'::regclass AND x.grantee = 0) AS no_public_column,
      NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = current_user
        AND (rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls)) AS unprivileged`)).rows[0];
    for (const ok of Object.values(boundary)) { assert.equal(ok,true); checks++; }
    if (role === 'app') {
      const acl = (await client.query(`SELECT
        has_table_privilege(current_user,'axiora.users','SELECT') AS sel,
        has_table_privilege(current_user,'axiora.users','INSERT') AS ins,
        has_table_privilege(current_user,'axiora.users','UPDATE') AS upd,
        has_any_column_privilege(current_user,'axiora.users','INSERT') AS col_ins,
        has_any_column_privilege(current_user,'axiora.users','UPDATE') AS col_upd,
        has_table_privilege(current_user,'axiora.users','DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN') AS other,
        has_any_column_privilege(current_user,'axiora.users','REFERENCES') AS col_ref`)).rows[0];
      assert.deepEqual(acl,{sel:true,ins:!hardened,upd:!hardened,col_ins:!hardened,col_upd:!hardened,other:false,col_ref:false}); checks++;
      const columns = (await client.query(`SELECT attname FROM pg_attribute
        WHERE attrelid = 'axiora.users'::regclass AND attnum > 0 AND NOT attisdropped ORDER BY attnum`)).rows;
      // Quoting is based on catalog identifiers, never user input.
      const quote = name => '"' + name.replaceAll('"','""') + '"';
      const denied = async sql => {
        await client.query('SAVEPOINT acl_probe');
        let denied = false;
        try { await client.query(sql); } catch (e) {
          if (e.code !== '42501') throw e;
          denied = true;
        } finally { await client.query('ROLLBACK TO SAVEPOINT acl_probe'); await client.query('RELEASE SAVEPOINT acl_probe'); }
        assert.equal(denied,true); checks++;
      };
      await client.query('EXPLAIN SELECT uid,email,role,account_status FROM axiora.users WHERE false'); checks++;
      if (hardened) {
        for (const {attname} of columns) {
          const col = quote(attname);
          await denied(`EXPLAIN UPDATE axiora.users SET ${col} = ${col} WHERE false`);
          await denied(`EXPLAIN INSERT INTO axiora.users (${col}) SELECT ${col} FROM axiora.users WHERE false`);
        }
        await denied("EXPLAIN INSERT INTO axiora.users DEFAULT VALUES");
        await denied("EXPLAIN INSERT INTO axiora.users (uid,role) VALUES ('__plan_only__','admin') ON CONFLICT (uid) DO UPDATE SET role = EXCLUDED.role");
      }
      for (const name of secrets) {
        const secretAcl = (await client.query(`SELECT
          has_table_privilege(current_user,$1,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN')
          OR has_any_column_privilege(current_user,$1,'SELECT,INSERT,UPDATE,REFERENCES') AS access`,[`axiora.${name}`])).rows[0];
        assert.equal(secretAcl.access,false); checks++;
        await denied(`EXPLAIN SELECT * FROM axiora.${quote(name)}`);
      }
    } else {
      const grants = (await client.query(`SELECT
        has_column_privilege(current_user,'axiora.users','uid','INSERT')
        AND has_column_privilege(current_user,'axiora.users','email','INSERT')
        AND has_column_privilege(current_user,'axiora.users','email_normalized','INSERT')
        AND has_column_privilege(current_user,'axiora.users','auth_version','UPDATE')
        AND NOT has_column_privilege(current_user,'axiora.users','role','INSERT')
        AND NOT has_column_privilege(current_user,'axiora.users','role','UPDATE') AS ok`)).rows[0];
      assert.equal(grants.ok,true); checks++;
    }
    await client.query('ROLLBACK'); client.release(); client = undefined;
  }
  console.log(`PASS: ${checks} read-only ACL/plan checks (${hardened ? 'V007' : 'V006 baseline; unsafe business writes still present'}). No DDL/DML executed.`);
} catch (e) {
  if (client) await client.query('ROLLBACK').catch(()=>{});
  console.error(`FAILED: ACL verification (${typeof e.code === 'string' ? e.code : 'assertion/internal'}); sensitive details suppressed.`);
  process.exitCode = 1;
} finally {
  client?.release(); await closePools(pools);
}
