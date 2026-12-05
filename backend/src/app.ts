import { registerAdminRoutes, type AdminOptions } from './admin-routes.js';
import { registerAiRoutes, aiTargets, type AiProxyOptions } from './ai-proxy.js';
import Fastify, { type FastifyInstance, type FastifyRequest } from 'fastify';
import { AuthError, normalizeEmail, type AuthService } from './auth.js';
import { checkPool, type ReadinessPool } from './db.js';
import { AuthRateLimiter } from './rate-limit.js';
import { registerConstatRoutes } from './constat-routes.js';
import type { ConstatService } from './constats.js';
import type { ProfileService } from './profiles.js';
import { registerProfileRoutes } from './profile-routes.js';
import { registerEvidenceRoutes } from './evidence-routes.js';
import type { EvidenceService } from './evidence.js';
import { registerWorkflowRoutes } from './workflow-routes.js';
import { registerInsuranceChangeRoutes } from './insurance-change-routes.js';
import type { InsuranceChangeService } from './insurance-change.js';
import type { WorkflowService } from './workflow.js';

export interface AppPools {
  readonly app: ReadinessPool;
  readonly auth: ReadinessPool;
}
export function buildApp(pools: AppPools): FastifyInstance { return buildAppWithAuth(pools); }

function bearerToken(authorization: string | undefined): string {
  if (!authorization || !/^Bearer [A-Za-z0-9_-]{43}$/.test(authorization)) return '';
  return authorization.slice(7);
}
const acknowledgement = { message: 'Registration request received' };
function credentialSchema(register: boolean) {
  return {
    querystring: { type: 'object', additionalProperties: false, properties: {} },
    body: {
      type: 'object', additionalProperties: false, required: ['email', 'password'],
      properties: {
        email: { type: 'string', minLength: 3, maxLength: 254 },
        password: { type: 'string', minLength: register ? 12 : 1, maxLength: 128 }
      }
    }
  };
}

export function buildAppWithAuth(pools: AppPools, auth?: AuthService, logStream?: { write(message: string): void }, constats?: ConstatService, profiles?: ProfileService, evidence?: EvidenceService, workflow?: WorkflowService, ai: AiProxyOptions = aiTargets(), admin?: AdminOptions, insuranceChanges?: InsuranceChangeService): FastifyInstance {
  const app = Fastify({
    trustProxy: false, bodyLimit: 4096, requestTimeout: 15_000,
    routerOptions: { maxParamLength: 1024 },
    ajv: { customOptions: { removeAdditional: false, coerceTypes: false, useDefaults: false } },
    logger: {
      stream: logStream,
      redact: ['req.headers.authorization', 'req.body', 'res.body'],
      serializers: { req: req => ({ method: req.method,
        url: req.routeOptions?.url ?? '[unmatched]' }) }
    }
  });
  const limiter = new AuthRateLimiter();
  const releases = new WeakMap<FastifyRequest, () => void>();
  const running = new WeakSet<FastifyRequest>();
  const release = (request: FastifyRequest) => { releases.get(request)?.(); releases.delete(request); };
  // A disconnected caller must not free capacity while Argon2/SQL still runs.
  const releaseIdle = (request: FastifyRequest) => { if (!running.has(request)) release(request); };
  app.addHook('onResponse', async request => { releaseIdle(request); });
  app.addHook('onRequestAbort', async request => { releaseIdle(request); });
  app.addHook('onTimeout', async request => { releaseIdle(request); });

  app.setErrorHandler((error, request, reply) => {
    const login = request.routeOptions.url === '/auth/login';
    const register = request.routeOptions.url === '/auth/register';
    if (login || register) {
      if (error instanceof AuthError) {
        if (error.statusCode >= 500) app.log.error('Authentication operation failed');
        return reply.code(error.statusCode).send({ error: error.message });
      }
      if (error instanceof Error && 'statusCode' in error
          && typeof error.statusCode === 'number' && error.statusCode < 500) {
        return reply.code(login ? 401 : 400).send({ error: login ? 'Invalid credentials' : 'Invalid registration input' });
      }
    }
    app.log.error('Request failed');
    return reply.code(500).send({ error: 'Authentication unavailable' });
  });
  app.get('/health', async () => ({ status: 'ok' }));
  app.get('/ready', async (_request, reply) => {
    try {
      await Promise.all([checkPool(pools.app), checkPool(pools.auth)]);
      return { status: 'ready' };
    } catch {
      app.log.error('Database readiness check failed');
      return reply.code(503).send({ status: 'not_ready' });
    }
  });
  for (const operation of ['register', 'login'] as const) {
    app.post<{ Body: { email: string; password: string } }>(`/auth/${operation}`, {
      schema: credentialSchema(operation === 'register'),
      onRequest: async (request, reply) => {
        // Raw TCP peer only; proxy headers never form a limit key.
        const decision = limiter.acquire(request.raw.socket.remoteAddress ?? 'unknown');
        if (!decision.allowed) {
          return reply.code(429).header('retry-after', decision.retryAfterSeconds)
            .send({ error: 'Too many authentication attempts' });
        }
        releases.set(request, decision.release);
      }
    }, async (request, reply) => {
      if (!auth) return reply.code(503).send({ error: 'Authentication unavailable' });
      let email: string;
      try { email = normalizeEmail(request.body.email); } catch {
        return reply.code(operation === 'login' ? 401 : 400)
          .send({ error: operation === 'login' ? 'Invalid credentials' : 'Invalid registration input' });
      }
      running.add(request);
      try {
        if (operation === 'register') {
          await auth.register(email, request.body.password);
          return reply.code(202).header('cache-control', 'no-store').send(acknowledgement);
        }
        return reply.header('cache-control', 'no-store').send(await auth.login(email, request.body.password));
      } finally {
        running.delete(request);
        release(request);
      }
    });
  }
  app.post('/auth/logout', async (request, reply) => {
    if (!auth) return reply.code(503).send({ error: 'Authentication unavailable' });
    try {
      await auth.logout(bearerToken(request.headers.authorization));
      return reply.code(204).send();
    } catch {
      return reply.code(500).send({ error: 'Authentication unavailable' });
    }
  });
  app.get('/auth/me', async (request, reply) => {
    if (!auth) return reply.code(503).send({ error: 'Authentication unavailable' });
    try {
      const user = await auth.me(bearerToken(request.headers.authorization));
      return reply.header('cache-control', 'no-store').send({ user });
    } catch (error) {
      const status = error instanceof AuthError ? error.statusCode : 500;
      return reply.code(status).send({ error: status === 401 ? 'Authentication required' : 'Authentication unavailable' });
    }
  });
  registerAdminRoutes(app, admin);
  registerAiRoutes(app, auth, ai, evidence);
  registerConstatRoutes(app, auth, constats, bearerToken);
  registerProfileRoutes(app, auth, profiles, bearerToken, workflow?.reconcilePartyB);
  registerInsuranceChangeRoutes(app, auth, insuranceChanges, bearerToken);
  registerEvidenceRoutes(app, auth, evidence, bearerToken);
  registerWorkflowRoutes(app, auth, workflow, bearerToken);
  return app;
}
