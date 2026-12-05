import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';
import { AuthError, type AuthService } from './auth.js';
import { ConstatError } from './constats.js';
import { profileKinds, profileETag, profileRepresentation, type ProfileKind, type ProfileService } from './profiles.js';
import { primaryPatchSchema, profileIdSchema, profileWriteSchema } from './profile-input.js';

export function registerProfileRoutes(app: FastifyInstance, auth: AuthService | undefined,
  service: ProfileService | undefined, bearerToken: (header: string | undefined) => string,
  reconcile?: (owner: string) => Promise<number>) {
  const owners = new WeakMap<FastifyRequest, string>();
  const querystring = { type: 'object', additionalProperties: false, properties: {} };
  const params = { type: 'object', additionalProperties: false, required: ['kind', 'id'],
    properties: { kind: { type: 'string', enum: profileKinds }, id: profileIdSchema } };
  const options = {
    onRequest: async (request: FastifyRequest, reply: FastifyReply) => {
      reply.header('cache-control', 'no-store');
      if (!auth || !service) return reply.code(503).send({ error: 'Profiles unavailable' });
      const token = bearerToken(request.headers.authorization);
      if (!token) throw new AuthError(401, 'Authentication required');
      const user = await auth.me(token);
      if (user.role !== 'user') throw new AuthError(401, 'Authentication required');
      owners.set(request, user.uid);
    },
    errorHandler: (error: Error & { statusCode?: number }, _request: FastifyRequest, reply: FastifyReply) => {
      const status = error instanceof AuthError || error instanceof ConstatError ? error.statusCode
        : error.statusCode && error.statusCode >= 400 && error.statusCode < 500 ? error.statusCode : 500;
      if (status >= 500) app.log.error('Profile operation failed');
      return reply.code(status).send({ error: status === 401 ? 'Authentication required'
        : error instanceof ConstatError ? error.message : status < 500 ? 'Invalid profile input' : 'Profiles unavailable' });
    }
  };
  const send = (reply: FastifyReply, resource: Record<string, unknown>) => reply
    .type('application/json; charset=utf-8').header('etag', profileETag(resource)).send(profileRepresentation(resource));
  async function afterProfileChange(owner: string, resource: Record<string, unknown>) {
    try { await reconcile?.(owner); }
    catch { app.log.warn({ event: 'party-b-reconciliation-deferred' }, 'Profile saved; reconciliation will retry'); }
    return resource;
  }
  app.post<{Params:{kind:ProfileKind;id:string};Body:{scanId?:string;ownerName?:string}}>('/profiles/:kind/:id/confirm',{
    ...options,schema:{params,querystring,body:{type:'object',additionalProperties:false,properties:{
      scanId:{type:'string',pattern:'^[A-Za-z0-9_-]{1,128}$'},ownerName:{type:'string',maxLength:512}}}}
  }, async (request, reply) => {
    const owner = owners.get(request)!;
    return send(reply, await afterProfileChange(owner, await service!.confirm(
      owner, request.params.kind, request.params.id, request.headers['if-match'], request.body.scanId, request.body.ownerName)));
  });
  app.get('/profiles/primary', { ...options, schema: { querystring } }, async (request, reply) =>
    send(reply, await service!.primary(owners.get(request)!)));
  app.patch<{ Body: Record<string, unknown> }>('/profiles/primary', {
    ...options, schema: { querystring, body: primaryPatchSchema }
  }, async (request, reply) => {
    const owner = owners.get(request)!;
    return send(reply, await afterProfileChange(owner, await service!.patchPrimary(owner, request.body, request.headers['if-match'])));
  });
  app.get<{ Params: { kind: ProfileKind; id: string } }>('/profiles/:kind/:id', {
    ...options, schema: { querystring, params }
  }, async (request, reply) => send(reply, await service!.get(owners.get(request)!, request.params.kind, request.params.id)));
  for (const method of ['PUT', 'PATCH'] as const) {
    app.route<{ Params: { kind: ProfileKind; id: string }; Body: Record<string, unknown> }>({
      method, url: '/profiles/:kind/:id', ...options, bodyLimit: 128 * 1024,
      schema: { querystring, params, body: { anyOf: profileKinds.map(kind => profileWriteSchema(kind, method === 'PUT')) } },
      handler: async (request, reply) => {
        const { kind, id } = request.params;
        // Service validation enforces the schema for this exact kind, not another
        // alternative admitted by the route's body union.
        const resource = method === 'PUT'
          ? await service!.create(owners.get(request)!, kind, id, request.body, request.headers['if-none-match'])
          : await service!.patch(owners.get(request)!, kind, id, request.body, request.headers['if-match']);
        if (method === 'PUT') reply.code(201).header('location', `/profiles/${kind}/${encodeURIComponent(id)}`);
        return send(reply, resource);
      }
    });
  }
}
