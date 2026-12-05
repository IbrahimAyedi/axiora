import type { FastifyInstance, FastifyRequest } from 'fastify';
import { AuthError, type AuthService } from './auth.js';
import type { AdminService } from './admin.js';
import type { EvidenceService } from './evidence.js';
import { ConstatError } from './constats.js';
import { insuranceKeySchema } from './insurance-change-routes.js';
import { AuthRateLimiter } from './rate-limit.js';
import type { createWorkflowService } from './workflow.js';

export interface AdminOptions {
  auth: AuthService; service: AdminService; evidence: EvidenceService;
  partyB?: Pick<ReturnType<typeof createWorkflowService>, 'inspectPartyB' | 'approvePartyB'>;
}
const id = { type: 'string', pattern: '^[A-Za-z0-9_-]{1,128}$' };
export function registerAdminRoutes(app: FastifyInstance, services?: AdminOptions) {
  const actors = new WeakMap<FastifyRequest, string>();
  const limiter = new AuthRateLimiter();
  app.addHook('onResponse', async (request, reply) => {
    const actor = actors.get(request);
    if (actor) app.log.info({ event: 'admin-operation', actor, route: request.routeOptions.url,
      status: reply.statusCode }, 'Admin audit');
  });
  const bearer = (request: FastifyRequest) => /^Bearer ([A-Za-z0-9_-]{43})$/.exec(request.headers.authorization ?? '')?.[1] ?? '';
  const handler = (error: Error & { statusCode?: number }, request: FastifyRequest, reply: import('fastify').FastifyReply) => {
    const status = error instanceof ConstatError || error instanceof AuthError ? error.statusCode
      : error.statusCode && error.statusCode < 500 ? error.statusCode : 503;
    app.log.info({ event: 'admin-request-denied', route: request.routeOptions.url, status }, 'Admin audit');
    return reply.code(status).send({ error: status === 403 ? 'Admin access required' : status === 401 ? 'Authentication required'
      : error instanceof ConstatError && status < 500 ? error.message : 'Admin unavailable' });
  };
  const onRequest = async (request: FastifyRequest, reply: import('fastify').FastifyReply) => {
    reply.header('cache-control', 'no-store');
    if (!services) return reply.code(503).send({ error: 'Local Admin not configured' });
    const token = bearer(request);
    if (!token) throw new AuthError(401, 'Authentication required');
    const user = await services.auth.me(token);
    if (user.role !== 'admin') throw new ConstatError(403, 'Admin access required');
    actors.set(request, user.uid);
  };
  const options = { onRequest, errorHandler: handler };
  app.post<{ Body: { email: string; password: string } }>('/admin/auth/login', {
    errorHandler: handler,
    schema: { body: { type: 'object', additionalProperties: false, required: ['email', 'password'], properties: {
      email: { type: 'string', minLength: 3, maxLength: 254 }, password: { type: 'string', minLength: 1, maxLength: 128 }
    } } }
  }, async (request, reply) => {
    reply.header('cache-control', 'no-store');
    const limit = limiter.acquire(request.raw.socket.remoteAddress ?? 'unknown');
    if (!limit.allowed) return reply.code(429).header('retry-after', limit.retryAfterSeconds).send({ error: 'Too many attempts' });
    try {
      if (!services) return reply.code(503).send({ error: 'Local Admin not configured' });
      const result = await services.auth.login(request.body.email, request.body.password);
      if (result.user.role !== 'admin') { await services.auth.logout(result.token); throw new ConstatError(403, 'Admin access required'); }
      app.log.info({ event: 'admin-login-success', actor: result.user.uid }, 'Admin audit');
      return result;
    } finally { limit.release(); }
  });
  app.get('/admin/auth/me', options, async request => ({ user: await services!.auth.me(bearer(request)) }));
  app.post('/admin/auth/logout', options, async (request, reply) => {
    await services!.auth.logout(bearer(request)); return reply.code(204).send();
  });
  for (const name of ['queue', 'submitted', 'users', 'insurance', 'notifications'] as const) app.get(`/admin/${name}`, options,
    async request => ({ data: await services!.service[name](actors.get(request)!) }));
  const params = { type: 'object', additionalProperties: false, required: ['owner', 'id'], properties: { owner: id, id } };
  if (services?.partyB) {
    const partyB = services.partyB;
    const target = { type: 'object', additionalProperties: false, required: ['uid'], properties: { uid: id } };
    app.get<{ Params: { uid: string } }>('/admin/users/:uid/party-b-verification',
      { ...options, schema: { params: target } }, request =>
        partyB.inspectPartyB(actors.get(request)!, request.params.uid));
    type Approval = Parameters<typeof partyB.approvePartyB>[2];
    app.post<{ Params: { uid: string }; Body: Approval }>('/admin/users/:uid/party-b-verification', {
      ...options, bodyLimit: 4096, schema: { params: target, body: {
        type: 'object', additionalProperties: false, required: ['fingerprint', 'source', 'evidenceReference'],
        properties: {
          fingerprint: { type: 'string', pattern: '^[0-9a-f]{64}$' },
          source: { type: 'string', enum: ['insurer_confirmation', 'independent_admin_review'] },
          evidenceReference: { type: 'string', pattern: '^[A-Za-z0-9_-]{16,128}$' },
          scope: params
        }
      } }
    }, request => partyB.approvePartyB(actors.get(request)!, request.params.uid, request.body));
  }
  app.get<{ Params: { owner: string; id: string } }>('/admin/constats/:owner/:id', { ...options, schema: { params } },
    async request => ({ constat: await services!.service.detail(actors.get(request)!, request.params.owner, request.params.id) }));
  app.post<{ Params: { owner: string; id: string }; Body: { decision: string; comment?: string; revision: number; idempotencyKey: string } }>(
    '/admin/constats/:owner/:id/decision', { ...options, schema: { params, body: {
      type: 'object', additionalProperties: false, required: ['decision', 'revision', 'idempotencyKey'], properties: {
        decision: { type: 'string', enum: ['approved', 'rejected'] }, comment: { type: 'string', maxLength: 4000 },
        revision: { type: 'integer', minimum: 0 }, idempotencyKey: { type: 'string', minLength: 16, maxLength: 256 }
      }
    } } }, async request => {
      const { decision, comment, revision, idempotencyKey } = request.body;
      const result = await services!.service.decide(actors.get(request)!, request.params.owner, request.params.id, decision, comment, revision, idempotencyKey);
      app.log.info({ event: 'admin-decision', actor: actors.get(request), owner: request.params.owner, constat: request.params.id, decision }, 'Admin audit');
      return result;
    });
  app.get<{ Params: { owner: string; id: string; scan: string }; Querystring: { variant?: 'annotation' } }>('/admin/constats/:owner/:id/evidence/:scan', {
    ...options, schema: { params: { ...params, required: ['owner', 'id', 'scan'], properties: { owner: id, id, scan: id } },
      querystring: { type: 'object', additionalProperties: false, properties: { variant: { const: 'annotation' } } } },
  }, async (request, reply) => {
    await services!.service.detail(actors.get(request)!, request.params.owner, request.params.id);
    const result = await services!.evidence.read(request.params.owner, request.params.id, request.params.scan,
      request.params.owner, request.query.variant === 'annotation');
    return { base64: result.bytes.toString('base64'), contentType: result.resource.contentType };
  });
  app.post<{ Params: { id: string }; Body: { decision: 'approved' | 'rejected'; comment?: string; idempotencyKey: string } }>(
    '/admin/insurance/:id/decision', {
      ...options, bodyLimit: 8192, schema: {
        params: { type: 'object', additionalProperties: false, required: ['id'], properties: { id } },
        body: { type: 'object', additionalProperties: false, required: ['decision', 'idempotencyKey'], properties: {
          decision: { type: 'string', enum: ['approved', 'rejected'] }, comment: { type: 'string', maxLength: 1000 },
          idempotencyKey: insuranceKeySchema
        } }
      }
    }, request => {
      const { decision, comment, idempotencyKey } = request.body;
      return services!.service.reviewInsurance(actors.get(request)!, request.params.id, decision, comment, idempotencyKey);
    });
  app.patch<{ Params: { id: string } }>('/admin/notifications/:id/read', {
    ...options, schema: { params: { type: 'object', additionalProperties: false, required: ['id'], properties: { id } } }
  }, async request => { await services!.service.markRead(actors.get(request)!, request.params.id); return { success: true }; });
}
