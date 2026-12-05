import type { FastifyInstance, FastifyRequest } from 'fastify';
import { AuthError, type AuthService } from './auth.js';
import { ConstatError, partyFields } from './constats.js';
import type { PartyBConfirmation, WorkflowService } from './workflow.js';
import { HandoffRateLimit } from './handoff-rate-limit.js';

export function registerWorkflowRoutes(app: FastifyInstance, auth: AuthService | undefined,
  service: WorkflowService | undefined, bearerToken: (header: string | undefined) => string) {
  const owners = new WeakMap<FastifyRequest, string>();
  const handoffLimit = new HandoffRateLimit();
  const invitationActorLimit = new HandoffRateLimit();
  const invitationPeerLimit = new HandoffRateLimit();
  const pointSchema = {
    type: 'object', additionalProperties: false, required: ['x', 'y'],
    properties: { x: { type: 'number', minimum: 0, maximum: 1 }, y: { type: 'number', minimum: 0, maximum: 1 },
      startsStroke: { type: 'boolean' } }
  };
  const params = { type: 'object', additionalProperties: false, required: ['id'], properties: {
    id: { type: 'string', minLength: 1, maxLength: 128, pattern: '^[A-Za-z0-9_-]+$' }
  } };
  const authOptions = {
    bodyLimit: 256 * 1024,
    onRequest: async (request: FastifyRequest, reply: import('fastify').FastifyReply) => {
      if (!auth || !service) return reply.code(503).send({ error: 'Workflow unavailable' });
      const user = await auth.me(bearerToken(request.headers.authorization));
      if (user.role !== 'user') throw new AuthError(401, 'Authentication required');
      owners.set(request, user.uid);
    },
    errorHandler: (error: Error & { statusCode?: number }, _request: FastifyRequest, reply: import('fastify').FastifyReply) => {
      const status = error instanceof ConstatError || error instanceof AuthError ? error.statusCode
        : error.statusCode && error.statusCode >= 400 && error.statusCode < 500 ? error.statusCode : 500;
      if (status >= 500) app.log.error('Workflow operation failed');
      return reply.code(status).send({ error: status >= 500 ? 'Workflow unavailable'
        : error instanceof ConstatError ? error.message : 'Authentication required',
        ...(error instanceof ConstatError && error.code ? { code: error.code } : {}) });
    }
  };
  const owner = (request: FastifyRequest) => owners.get(request)!;
  app.post<{ Params: { id: string }; Body: { side: 'A' | 'B'; points: unknown[]; revision: number } }>('/constats/:id/signature', {
    ...authOptions, schema: { params, body: {
      type: 'object', additionalProperties: false, required: ['side', 'points', 'revision'],
      properties: {
        side: { type: 'string', enum: ['A', 'B'] },
        revision: { type: 'integer', minimum: 0 },
        points: { type: 'array', minItems: 1, maxItems: 5000, items: pointSchema }
      }
    } }
  }, async request => service!.sign(owner(request), request.params.id, owner(request), request.body.side, request.body.points as never, request.body.revision));
  app.post<{ Params: { ownerUid: string; id: string }; Body: { side: 'A' | 'B'; points: unknown[]; revision: number } }>('/constats/:ownerUid/:id/signature', {
    ...authOptions, schema: { params: { ...params, required: ['ownerUid', 'id'], properties: { ...params.properties, ownerUid: params.properties.id } }, body: {
      type: 'object', additionalProperties: false, required: ['side', 'points', 'revision'],
      properties: {
        side: { type: 'string', enum: ['A', 'B'] },
        revision: { type: 'integer', minimum: 0 },
        points: { type: 'array', minItems: 1, maxItems: 5000, items: pointSchema }
      }
    } }
  }, async request => service!.sign(request.params.ownerUid, request.params.id, owner(request), request.body.side, request.body.points as never, request.body.revision));
  app.post<{ Params: { id: string }; Body: { idempotencyKey: string; expectedVersion?: number;
    signature?: Array<{ x: number; y: number; startsStroke?: boolean }> } }>('/constats/:id/submit', {
    ...authOptions, schema: { params, body: { type: 'object', additionalProperties: false, required: ['idempotencyKey'],
      dependencies: { expectedVersion: ['signature'], signature: ['expectedVersion'] },
      properties: { idempotencyKey: { type: 'string', minLength: 16, maxLength: 256 },
        expectedVersion: { type: 'integer', minimum: 1 },
        signature: { type: 'array', minItems: 1, maxItems: 5000, items: pointSchema }
      } } }
  }, async request => {
    handoffLimit.check(owner(request));
    const { idempotencyKey, expectedVersion, signature } = request.body;
    return service!.submit(owner(request), request.params.id, owner(request), idempotencyKey,
      expectedVersion !== undefined && signature ? { expectedVersion, signature } : undefined);
  });
  app.post<{ Params: { id: string } }>('/constats/:id/party-b-invitation', {
    ...authOptions, schema: { params }, bodyLimit: 1024
  }, async (request, reply) => {
    invitationActorLimit.check(owner(request));
    reply.header('cache-control', 'no-store');
    return service!.issuePartyBInvitation(owner(request), request.params.id);
  });
  app.delete<{ Params: { id: string } }>('/constats/:id/party-b-invitation', {
    ...authOptions, schema: { params }
  }, async (request, reply) => {
    await service!.revokePartyBInvitation(owner(request), request.params.id);
    return reply.code(204).send();
  });
  app.post<{ Body: { invitation: string } }>('/constat-invitations/claim', {
    ...authOptions, bodyLimit: 1024, schema: { body: {
      type: 'object', additionalProperties: false, required: ['invitation'],
      properties: { invitation: { type: 'string', pattern: '^[A-Za-z0-9_-]{43}$' } }
    } }
  }, async (request, reply) => {
    invitationActorLimit.check(owner(request));
    invitationPeerLimit.check(request.raw.socket.remoteAddress ?? 'unknown');
    reply.header('cache-control', 'no-store');
    return service!.claimPartyBInvitation(owner(request), request.body.invitation);
  });
  app.patch<{ Params: { ownerUid: string; id: string }; Body: {
    kind: 'driver' | 'vehicle' | 'insurance'; snapshot: Record<string, unknown>; revision: number; version: number
  } }>('/constats/:ownerUid/:id/party-data', {
    ...authOptions, schema: {
      params: { ...params, required: ['ownerUid', 'id'], properties: { ...params.properties, ownerUid: params.properties.id } },
      body: { type: 'object', additionalProperties: false, required: ['kind','snapshot','revision','version'], properties: {
        kind: { type: 'string', enum: ['driver','vehicle','insurance'] },
        snapshot: { type: 'object', maxProperties: 6 },
        revision: { type: 'integer', minimum: 1 }, version: { type: 'integer', minimum: 1 }
      } }
    }
  }, async request => service!.savePartyB(request.params.ownerUid, request.params.id, owner(request),
    request.body.kind, request.body.snapshot, request.body.revision, request.body.version));
  app.get<{ Params: { ownerUid: string; id: string } }>('/constats/:ownerUid/:id/party-view', {
    ...authOptions, schema: { params: { type: 'object', additionalProperties: false, required: ['ownerUid', 'id'],
      properties: {
        ownerUid: { type: 'string', minLength: 1, maxLength: 128, pattern: '^[A-Za-z0-9_-]+$' },
        id: params.properties.id
      } }, querystring: { type: 'object', additionalProperties: false, properties: {} } }
  }, async request => service!.getForPartyB(request.params.ownerUid, request.params.id, owner(request)));
  app.post<{ Params: { ownerUid: string; id: string }; Body: {
    decision: 'accepted' | 'rejected' | 'correction'; reason?: string; idempotencyKey?: string; confirmation?: PartyBConfirmation
  } }>('/constats/:ownerUid/:id/response', {
    ...authOptions, schema: { params: { type: 'object', additionalProperties: false, required: ['ownerUid', 'id'],
      properties: {
        ownerUid: { type: 'string', minLength: 1, maxLength: 128, pattern: '^[A-Za-z0-9_-]+$' },
        id: params.properties.id
      } }, body: { type: 'object', additionalProperties: false, required: ['decision', 'idempotencyKey'],
      properties: { decision: { type: 'string', enum: ['accepted', 'rejected', 'correction'] },
        reason: { type: 'string', maxLength: 4000, pattern: '^[^\\u0000]*$' },
        idempotencyKey: { type: 'string', minLength: 16, maxLength: 256 },
        confirmation: { type: 'object', additionalProperties: false, required: ['revision','version','form'], properties: {
          revision: { type: 'integer', minimum: 1 }, version: { type: 'integer', minimum: 1 },
          form: { type: 'object', additionalProperties: false, required: ['signature'], properties: partyFields },
          ...Object.fromEntries(['nationalId','driverPhone','vin','ownerName','policyHolderName','policyType']
            .map(key => [key, { type: 'string', maxLength: 4000, pattern: '^[^\\u0000]*$' }]))
        } }
      } } }
  }, async request => service!.respond(request.params.ownerUid, request.params.id, owner(request), request.body.decision,
    request.body.reason, request.body.idempotencyKey, request.body.confirmation));
  app.get<{ Querystring: { limit?: string; offset?: string } }>('/notifications', {
    ...authOptions, schema: { querystring: { type: 'object', additionalProperties: false, properties: {
      limit: { type: 'string', pattern: '^(?:[1-9]|[1-9][0-9]|100)$' },
      offset: { type: 'string', pattern: '^(?:0|[1-9][0-9]{0,5})$' }
    } } }
  }, async request => {
    const uid = owner(request);
    if (!request.query.offset || request.query.offset === '0') {
      try { await service!.reconcilePartyB?.(uid); }
      catch { app.log.warn({ event: 'party-b-reconciliation-deferred' }, 'Notifications remain available'); }
    }
    return { notifications: await service!.listNotifications(uid, Number(request.query.limit ?? 50), Number(request.query.offset ?? 0)) };
  });
  app.patch<{ Params: { id: string } }>('/notifications/:id/read', {
    ...authOptions, schema: { params: { type: 'object', additionalProperties: false, required: ['id'],
      properties: { id: { type: 'string', minLength: 1, maxLength: 128, pattern: '^[A-Za-z0-9_-]+$' } } } }
  }, async request => {
    await service!.markNotificationRead(owner(request), request.params.id);
    return { read: true };
  });
}
