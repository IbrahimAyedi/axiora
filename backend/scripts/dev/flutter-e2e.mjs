import { createInsuranceChangeService } from '../../dist/insurance-change.js';
import { createAdminService } from '../../dist/admin.js';
import { aiTargets } from '../../dist/ai-proxy.js';
// Dedicated manual E2E backend. No provisioning or fixture creation.
import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { DatabaseError, Pool } from 'pg';
import { checkFiles, credentials, guard, target } from './flutter-e2e-safety.mjs';
import { buildAppWithAuth } from '../../dist/app.js';
import { createAuthService } from '../../dist/auth.js';
import { createConstatService } from '../../dist/constats.js';
import { createProfileService } from '../../dist/profiles.js';
import { createEvidenceService } from '../../dist/evidence.js';
import { createWorkflowService } from '../../dist/workflow.js';
import { loadPreparedPartyB } from './party-b-1417-enrollment.mjs';

const transportErrors = new Set(['ECONNREFUSED', 'ECONNRESET', 'ETIMEDOUT', 'EHOSTUNREACH', 'ENETUNREACH', 'EPIPE']);
function reportPoolFailure(role, error) {
  if (error instanceof DatabaseError && /^[0-9A-Z]{5}$/.test(error.code ?? '')) {
    console.error(`E2E pool=${role} SQLSTATE=${error.code}`);
    return;
  }
  const type = transportErrors.has(error?.code) ? error.code
    : error instanceof assert.AssertionError ? 'AssertionError'
    : error instanceof TypeError ? 'TypeError' : 'Error';
  console.error(`E2E pool=${role} type=${type}`);
}

const pools = [];
let stage = 'isolation-files';
try {
  assert.deepEqual(process.argv.slice(2), ['--execute-flutter-e2e']);
  const manifest = await checkFiles();
  stage = 'local-credentials';
  const secrets = await credentials();
  function pool(role, password, operator) {
    const raw = new Pool({ ...target, user: role, password, max: 4, ssl: false, connectionTimeoutMillis: 3000,
      statement_timeout: 5000, application_name: 'axiora-flutter-e2e' });
    pools.push(raw);
    const guarded = guard(raw, role, manifest, operator);
    return {
      connect: guarded.connect,
      async query(sql, values) {
        try { return await guarded.query(sql, values); }
        catch (error) {
          if (sql === 'SELECT 1') reportPoolFailure(role, error);
          throw error;
        }
      }
    };
  }
  const operator = pool('axiora_e2e_operator', secrets.operator);
  stage = 'physical-and-sql-identity';
  await operator.query('SELECT 1');
  const appPool = pool('axiora_app', secrets.app, operator);
  const authPool = pool('axiora_auth', secrets.auth, operator);
  stage = 'app-configuration';
  const prepared = await loadPreparedPartyB(manifest);
  const { passwordHash, ...authority } = prepared ?? {};
  const auth = createAuthService(authPool, undefined, 'user', prepared);
  const constats = createConstatService(appPool);
  const profiles = createProfileService(appPool);
  const evidence = createEvidenceService(appPool, resolve(process.cwd(), '.local/evidence-e2e'));
  const workflow = createWorkflowService(appPool, reason =>
    app.log.info({ event: 'party-b-legacy-invitation-denied', reason }, 'Invitation eligibility'),
    passwordHash ? authority : undefined);
  
  const app = buildAppWithAuth({ app: appPool, auth: authPool }, auth, process.env.AXIORA_ENABLE_LOCAL_ADMIN_PASSWORD === '1' ? undefined : { write() {} },
    constats, profiles, evidence, workflow, aiTargets(),
    process.env.AXIORA_ENABLE_LOCAL_ADMIN_PASSWORD === '1' ? {
      auth: createAuthService(authPool, undefined, 'admin'), service: createAdminService(appPool), evidence,
      partyB: workflow
    } : undefined, createInsuranceChangeService(appPool));
  app.addHook('onRequest', async (request, reply) => {
    if (request.routeOptions.url === '/auth/register') {
      try { await operator.query('SELECT 1'); }
      catch { return reply.code(503).send({ error: 'Registration unavailable' }); }
    }
  });
  app.get('/dev/target', async (_request, reply) => {
    await operator.query('SELECT 1');
    return reply.header('cache-control', 'no-store').send({ mode: 'flutter-e2e', database: target.database,
      databasePort: target.port, httpPort: 3302 });
  });
  stage = 'loopback-http-listener';
  await app.listen({ host: '127.0.0.1', port: 3302 });
  console.log('E2E ready: HTTP 127.0.0.1:3302 -> PostgreSQL 127.0.0.1:55440/axiora_flutter_e2e. Ordinary registration enabled.');
  const stop = async () => { await app.close(); await Promise.all(pools.map(p => p.end())); };
  process.once('SIGINT', () => void stop()); process.once('SIGTERM', () => void stop());
} catch {
  console.error('E2E startup refused at stage ' + stage + '; private details suppressed.');
  await Promise.all(pools.map(p => p.end())); process.exitCode = 1;
}
