import { createInsuranceChangeService } from './insurance-change.js';
import { createAdminService } from './admin.js';
import { aiTargets } from './ai-proxy.js';
import { buildAppWithAuth } from './app.js';
import { createAuthService } from './auth.js';
import { loadConfig } from './config.js';
import { closePools, createPools } from './db.js';
import { createConstatService } from './constats.js';
import { createProfileService } from './profiles.js';
import { createEvidenceService } from './evidence.js';
import { createWorkflowService } from './workflow.js';

const config = loadConfig();
const pools = createPools(config);
const workflow = createWorkflowService(pools.app, reason =>
  app.log.info({ event: 'party-b-legacy-invitation-denied', reason }, 'Invitation eligibility'));
const app = buildAppWithAuth(pools, createAuthService(pools.auth), undefined, createConstatService(pools.app), createProfileService(pools.app), createEvidenceService(pools.app), workflow, aiTargets(),
  process.env.AXIORA_ENABLE_LOCAL_ADMIN_PASSWORD === '1' ? {
    auth: createAuthService(pools.auth, undefined, 'admin'),
    service: createAdminService(pools.app), evidence: createEvidenceService(pools.app), partyB: workflow
  } : undefined, createInsuranceChangeService(pools.app));

async function shutdown(signal: string): Promise<void> {
  app.log.info({ signal }, 'Shutting down');
  try {
    await app.close();
    await closePools(pools);
    process.exitCode = 0;
  } catch (error) {
    app.log.error({ err: error }, 'Graceful shutdown failed');
    process.exitCode = 1;
  }
}

process.once('SIGINT', () => void shutdown('SIGINT'));
process.once('SIGTERM', () => void shutdown('SIGTERM'));

try {
  await app.listen({ host: config.host, port: config.port });
} catch (error) {
  app.log.error({ err: error }, 'Server startup failed');
  await closePools(pools);
  process.exitCode = 1;
}
