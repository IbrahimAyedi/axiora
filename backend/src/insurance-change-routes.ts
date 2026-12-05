import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';
import { AuthError, type AuthService } from './auth.js';
import { ConstatError } from './constats.js';
import type { InsuranceChangeService } from './insurance-change.js';

export const insuranceKeySchema = { type: 'string', pattern: '^[A-Za-z0-9_-]{16,128}$' };
export function registerInsuranceChangeRoutes(app: FastifyInstance, auth: AuthService | undefined,
  service: InsuranceChangeService | undefined, bearerToken: (header: string | undefined) => string) {
  const owners = new WeakMap<FastifyRequest, string>();
  const options = {
    onRequest: async (request: FastifyRequest, reply: FastifyReply) => {
      reply.header('cache-control', 'no-store');
      if (!auth || !service) return reply.code(503).send({ error: 'Insurance changes unavailable' });
      const token = bearerToken(request.headers.authorization);
      if (!token) throw new AuthError(401, 'Authentication required');
      const user = await auth.me(token);
      if (user.role !== 'user') throw new ConstatError(403, 'User access required');
      owners.set(request, user.uid);
    },
    errorHandler: (error: Error & { statusCode?: number }, _request: FastifyRequest, reply: FastifyReply) => {
      const known = error instanceof AuthError || error instanceof ConstatError;
      const status = known ? error.statusCode : error.statusCode && error.statusCode < 500 ? error.statusCode : 503;
      if (status >= 500) app.log.error('Insurance change operation failed');
      return reply.code(status).send({ error: status >= 500 ? 'Insurance changes unavailable'
        : known ? error.message : 'Invalid insurance request' });
    }
  };
  app.get('/insurance-change', options, request => service!.state(owners.get(request)!));
  app.post<{ Body: { expectedContract: string; requestedContract: string; reason: string; idempotencyKey: string } }>(
    '/insurance-change', { ...options, bodyLimit: 8192, schema: { body: {
      type: 'object', additionalProperties: false, required: ['expectedContract', 'requestedContract', 'reason', 'idempotencyKey'],
      properties: {
        expectedContract: { type: 'string', minLength: 1, maxLength: 100 },
        requestedContract: { type: 'string', minLength: 1, maxLength: 100 },
        reason: { type: 'string', maxLength: 1000 }, idempotencyKey: insuranceKeySchema
      }
    } } }, request => {
      const { expectedContract, requestedContract, reason, idempotencyKey } = request.body;
      return service!.submit(owners.get(request)!, expectedContract, requestedContract, reason, idempotencyKey);
    });
}
