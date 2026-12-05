import type { FastifyInstance, FastifyRequest } from 'fastify';
import { AuthError, type AuthService } from './auth.js';
import { ConstatError } from './constats.js';
import type { EvidenceService, EvidenceUpload } from './evidence.js';

const id = { type: 'string', minLength: 1, maxLength: 128, pattern: '^[A-Za-z0-9_-]+$' };
const uploadSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['scanId', 'scanType', 'purpose', 'position', 'contentType', 'base64'],
  properties: {
    scanId: id, correctionRequestId: id,
    scanType: { type: 'string', enum: ['insurance', 'carte_grise', 'driver_license', 'vehicle_photo', 'other'] },
    purpose: { type: 'string', enum: ['photo', 'supporting_document'] },
    position: { type: 'integer', minimum: 0, maximum: 2000 },
    contentType: { type: 'string', enum: ['image/jpeg', 'image/png', 'image/webp'] },
    base64: { type: 'string', minLength: 8, maxLength: 11184812 }
  }
};

export function registerEvidenceRoutes(
  app: FastifyInstance,
  auth: AuthService | undefined,
  evidence: EvidenceService | undefined,
  bearerToken: (header: string | undefined) => string
) {
  const owners = new WeakMap<FastifyRequest, string>();
  const options = {
    bodyLimit: 12 * 1024 * 1024,
    onRequest: async (request: FastifyRequest, reply: import('fastify').FastifyReply) => {
      reply.header('cache-control', 'no-store');
      if (!auth || !evidence) return reply.code(503).send({ error: 'Evidence unavailable' });
      const token = bearerToken(request.headers.authorization);
      if (!token) throw new AuthError(401, 'Authentication required');
      const user = await auth.me(token);
      if (user.role !== 'user') throw new AuthError(401, 'Authentication required');
      owners.set(request, user.uid);
    },
    errorHandler: (error: Error & { statusCode?: number }, _request: FastifyRequest, reply: import('fastify').FastifyReply) => {
      const status = error instanceof ConstatError || error instanceof AuthError ? error.statusCode
        : error.statusCode && error.statusCode >= 400 && error.statusCode < 500 ? error.statusCode : 500;
      if (status >= 500) app.log.error('Evidence operation failed');
      return reply.code(status).send({ error: status === 401 ? 'Authentication required'
        : error instanceof ConstatError ? error.message : status < 500 ? 'Invalid evidence input' : 'Evidence unavailable' });
    }
  };
  const params = { type: 'object', additionalProperties: false, required: ['id', 'scanId'], properties: { id, scanId: id } };
  app.post<{ Params: { id: string }; Body: EvidenceUpload }>('/constats/:id/evidence', {
    ...options,
    schema: { params: { type: 'object', additionalProperties: false, required: ['id'], properties: { id } }, querystring: { type: 'object', additionalProperties: false, properties: {} }, body: uploadSchema }
  }, async (request, reply) => {
    const resource = await evidence!.upload(owners.get(request)!, request.params.id, request.body);
    return reply.code(201).send({ evidence: resource });
  });
  app.get<{ Params: { id: string; scanId: string }; Querystring: { ownerUid?: string } }>('/constats/:id/evidence/:scanId', {
    ...options,
    schema: { params, querystring: { type: 'object', additionalProperties: false, properties: { ownerUid: id } } }
  }, async (request, reply) => {
    const actor = owners.get(request)!;
    const result = await evidence!.read(request.query.ownerUid ?? actor, request.params.id, request.params.scanId, actor);
    return reply.type(result.resource.contentType).send(result.bytes);
  });
}
