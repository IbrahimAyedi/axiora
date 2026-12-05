// Read-only consistency check for the single explicitly approved synthetic user.
// Input through stdin; never print identity, hashes, credentials or tokens.
import { loadConfig } from '../dist/config.js';
import { createPools, closePools } from '../dist/db.js';

let pools;
let client;
try {
  let input = '';
  for await (const chunk of process.stdin) input += chunk;
  const { uid, hashes } = JSON.parse(input);
  if (typeof uid !== 'string' || !Array.isArray(hashes) || hashes.length !== 1
      || !hashes.every(h => typeof h === 'string' && /^[a-f0-9]{64}$/.test(h))) throw new Error();
  pools = createPools(loadConfig());
  client = await pools.auth.connect();
  await client.query('BEGIN READ ONLY');
  const result = await client.query(`
    SELECT u.role = 'user' AND u.account_status = 'active'
      AND u.email_normalized LIKE 'synthetic-task5b1-%@example.invalid'
      AND (SELECT count(*) FROM axiora.auth_credentials c WHERE c.user_uid = u.uid) = 1
      AND EXISTS (SELECT 1 FROM axiora.auth_credentials c WHERE c.user_uid = u.uid
                  AND c.password_hash LIKE '$argon2id$%')
      AND (SELECT count(*) FROM axiora.auth_sessions s WHERE s.user_uid = u.uid) = 1
      AND (SELECT count(*) FROM axiora.auth_sessions s WHERE s.user_uid = u.uid
           AND s.refresh_hash = ANY($2::text[]) AND s.revoked_at IS NOT NULL
           AND s.expires_at > s.created_at AND s.auth_version = u.auth_version) = 1 AS ok
    FROM axiora.users u WHERE u.uid = $1`, [uid, hashes]);
  if (result.rows.length !== 1 || result.rows[0].ok !== true) throw new Error();
  await client.query('ROLLBACK');
  console.log('PASS: read-only database consistency check.');
} catch {
  if (client) await client.query('ROLLBACK').catch(() => {});
  console.error('FAILED: database consistency check; sensitive details suppressed.');
  process.exitCode = 1;
} finally {
  client?.release();
  if (pools) await closePools(pools);
}
