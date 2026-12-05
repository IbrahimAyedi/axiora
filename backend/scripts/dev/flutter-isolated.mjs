import { createInsuranceChangeService } from '../../dist/insurance-change.js';
import { createAdminService } from '../../dist/admin.js';
import { aiTargets } from '../../dist/ai-proxy.js';
// DEV only. Never reads .env or the production configuration. No provisioning.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { Pool } from 'pg';
import { sandbox, target, approval, loadManifest, guardedPool } from '../integration/safety.mjs';
import { buildAppWithAuth } from '../../dist/app.js';
import { createAuthService } from '../../dist/auth.js';
import { createConstatService } from '../../dist/constats.js';
import { createProfileService } from '../../dist/profiles.js';
import { createEvidenceService } from '../../dist/evidence.js';
import { createWorkflowService } from '../../dist/workflow.js';

const env = { ...process.env };
for (const key of Object.keys(env)) if (/^PG/i.test(key) || key === 'DATABASE_URL' || key.startsWith('AXIORA_IT_')) delete env[key];
const decrypted = spawnSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
  '$s=ConvertTo-SecureString ([Console]::In.ReadToEnd().Trim()); [System.Net.NetworkCredential]::new("",$s).Password'],
  { input: await readFile(resolve(sandbox, 'credentials.dpapi'), 'utf8'), encoding: 'utf8', windowsHide: true, env });
assert.equal(decrypted.status, 0, 'Isolated credentials unavailable');
const credentials = JSON.parse(decrypted.stdout);
const manifest = await loadManifest(process.argv.slice(2), { ...env, AXIORA_IT_APPROVAL: approval,
  AXIORA_IT_OPERATOR_PASSWORD: credentials.operator, AXIORA_IT_APP_PASSWORD: credentials.app,
  AXIORA_IT_AUTH_PASSWORD: credentials.auth });
const pools = [];
let operator;
function pool(role, password, admin = false) {
  const raw = new Pool({ ...target, user: role, password, max: 4, ssl: false,
    connectionTimeoutMillis: 3000, statement_timeout: 5000, application_name: 'axiora-flutter-isolated-dev' });
  pools.push(raw);
  return guardedPool(raw, role, manifest, admin, admin ? undefined : () => operator.query('SELECT 1'));
}
try {
  operator = pool('axiora_it_operator', credentials.operator, true);
  const accounts = await operator.query(`SELECT count(*)::int total,
    count(*) FILTER (WHERE EXISTS (SELECT 1 FROM axiora.auth_credentials c WHERE c.user_uid=u.uid))::int with_credentials
    FROM axiora.users u WHERE u.email_normalized IN ($1,$2)`,
  ['synthetic-a@axiora.invalid', 'synthetic-b@axiora.invalid']);
  assert.equal(accounts.rows[0].total, 2, 'Expected existing synthetic users');
  const appPool = pool('axiora_app', credentials.app);
  const authPool = pool('axiora_auth', credentials.auth);
  const auth = createAuthService(authPool);
  const constats = createConstatService(appPool);
  const profiles = createProfileService(appPool);
  const evidence = createEvidenceService(appPool, resolve(sandbox, 'evidence-isolated-dev'));
  const workflow = createWorkflowService(appPool);
  
  const app = buildAppWithAuth({ app: appPool, auth: authPool }, auth, process.env.AXIORA_ENABLE_LOCAL_ADMIN_PASSWORD === '1' ? undefined : { write() {} },
    constats, profiles, evidence, workflow, aiTargets(),
    process.env.AXIORA_ENABLE_LOCAL_ADMIN_PASSWORD === '1' ? {
      auth: createAuthService(authPool, undefined, 'admin'), service: createAdminService(appPool), evidence
    } : undefined, createInsuranceChangeService(appPool));
  app.addHook('onRequest', async (request, reply) => {
    if (request.url.split('?')[0] === '/auth/register') return reply.code(403).send({ error: 'Registration disabled in isolated DEV' });
  });
  app.get('/dev/target', async (_request, reply) => {
    await operator.query('SELECT 1'); // Physical identity and marker verified on every request.
    return reply.header('cache-control', 'no-store').send({ mode: 'isolated-dev', database: target.database,
      databasePort: target.port, httpPort: 3301 });
  });
  await app.listen({ host: '127.0.0.1', port: 3301 });
  console.log(`Isolated DEV ready: HTTP 127.0.0.1:3301 -> PostgreSQL 127.0.0.1:55439/axiora_constats_it. Existing accounts with credentials: ${accounts.rows[0].with_credentials}/2.`);
  const stop = async () => { await app.close(); await Promise.all(pools.map(p => p.end())); };
  process.once('SIGINT', () => void stop());
  process.once('SIGTERM', () => void stop());
} catch {
  console.error('Isolated DEV startup refused; private details suppressed.');
  await Promise.all(pools.map(p => p.end()));
  process.exitCode = 1;
}
