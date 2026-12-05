import type { FastifyInstance, FastifyRequest } from 'fastify';
import { AuthError, type AuthService } from './auth.js';
import { ConstatError, constatRepresentation, constatETag, draftSchema, idSchema, type ConstatService } from './constats.js';

export function registerConstatRoutes(app: FastifyInstance, auth: AuthService | undefined,
  service: ConstatService | undefined, bearerToken: (header: string | undefined) => string) {
  const owners = new WeakMap<FastifyRequest, string>();
  const emptyQuery = { type: 'object', additionalProperties: false, properties: {} };
  const params = { type: 'object', additionalProperties: false, required: ['id'], properties: { id: idSchema } };
  const options = {
    bodyLimit: 128 * 1024,
    onRequest: async (request: FastifyRequest, reply: import('fastify').FastifyReply) => {
      reply.header('cache-control', 'no-store');
      if (!auth || !service) return reply.code(503).send({ error: 'Constats unavailable' });
      const token = bearerToken(request.headers.authorization);
      if (!token) throw new AuthError(401, 'Authentication required');
      const user = await auth.me(token);
      if (user.role !== 'user') throw new AuthError(401, 'Authentication required');
      owners.set(request, user.uid);
    },
    errorHandler: (error: Error & { statusCode?: number }, _request: FastifyRequest, reply: import('fastify').FastifyReply) => {
      const status = error instanceof ConstatError || error instanceof AuthError ? error.statusCode
        : error.statusCode && error.statusCode >= 400 && error.statusCode < 500 ? error.statusCode : 500;
      if (status >= 500) app.log.error('Constat operation failed');
      return reply.code(status).send({ error: status === 401 ? 'Authentication required'
        : error instanceof ConstatError ? error.message : status < 500 ? 'Invalid draft input' : 'Constats unavailable' });
    }
  };
  const sendResource = (reply: import('fastify').FastifyReply, constat: Record<string, unknown>) =>
    reply.type('application/json; charset=utf-8').header('etag', constatETag(constat)).send(constatRepresentation(constat));
  const owner = (request: FastifyRequest) => owners.get(request)!;
  app.post<{ Body: Record<string, unknown> }>('/constats', {
    ...options, schema: { querystring: emptyQuery, body: draftSchema }
  }, async (request, reply) => {
    const constat = await service!.create(owner(request), request.body);
    reply.code(201).header('location', `/constats/${constat.id}`);
    return sendResource(reply, constat);
  });
  app.post<{Params:{id:string};Body:{kind:'driver'|'vehicle'|'insurance'}}>('/constats/:id/recapture',{
    ...options,schema:{params,querystring:emptyQuery,body:{type:'object',additionalProperties:false,required:['kind'],properties:{kind:{type:'string',enum:['driver','vehicle','insurance']}}}}
  },async(request,reply)=>sendResource(reply,await service!.recapture(owner(request),request.params.id,request.body.kind,request.headers['if-match'])));
  app.post<{Params:{id:string};Body:{payload:Record<string,unknown>;requestId:string;baseRevision:number;signature:unknown[];idempotencyKey:string;recapture?:Array<{kind:string;id:string;updatedAt:string}>}}>('/constats/:id/correction-resubmit',{
    ...options,schema:{params,querystring:emptyQuery,body:{type:'object',additionalProperties:false,required:['payload','requestId','baseRevision','signature','idempotencyKey'],properties:{
      recapture:{type:'array',maxItems:3,items:{type:'object',additionalProperties:false,required:['kind','id','updatedAt'],properties:{kind:{type:'string',enum:['driver','vehicle','insurance']},id:{type:'string',minLength:1,maxLength:1024},updatedAt:{type:'string',format:'date-time'}}}},
      payload:draftSchema,requestId:idSchema,baseRevision:{type:'integer',minimum:1},idempotencyKey:{type:'string',minLength:16,maxLength:256},
      signature:{type:'array',minItems:1,maxItems:2000,items:{type:'object',additionalProperties:false,required:['x','y'],properties:{x:{type:'number',minimum:0,maximum:1},y:{type:'number',minimum:0,maximum:1},startsStroke:{type:'boolean'}}}}
    }}}
  },async(request,reply)=>sendResource(reply,await service!.resubmitCorrection(owner(request),request.params.id,request.body.payload,request.body.requestId,request.body.baseRevision,request.body.signature,request.body.idempotencyKey,request.headers['if-match'],request.body.recapture)));
  app.get<{ Querystring: { limit?: string; offset?: string } }>('/constats', {
    ...options, schema: { querystring: { type: 'object', additionalProperties: false, properties: {
      limit: { type: 'string', pattern: '^(?:[1-9]|[1-9][0-9]|100)$' },
      offset: { type: 'string', pattern: '^(?:0|[1-9][0-9]{0,5})$' }
    } } }
  }, async request => ({ constats: await service!.list(owner(request), Number(request.query.limit ?? 50), Number(request.query.offset ?? 0)) }));
  app.get<{ Params: { id: string } }>('/constats/:id', {
    ...options, schema: { params, querystring: emptyQuery }
  }, async (request, reply) => sendResource(reply, await service!.get(owner(request), request.params.id)));
  app.delete<{ Params: { id: string } }>('/constats/:id', {
    ...options, schema: { params, querystring: emptyQuery }
  }, async (request, reply) => {
    await service!.discard(owner(request), request.params.id);
    return reply.code(204).send();
  });
  app.patch<{ Params: { id: string }; Body: Record<string, unknown> }>('/constats/:id', {
    ...options, schema: { params, querystring: emptyQuery, body: { ...draftSchema, minProperties: 1 } }
  }, async (request, reply) => sendResource(reply, await service!.patch(owner(request), request.params.id, request.body, request.headers['if-match'])));
}
