import { createHash, createHmac, randomUUID } from 'node:crypto';
import type { FastifyInstance, FastifyRequest } from 'fastify';
import type { AuthService } from './auth.js';
import { ConstatError } from './constats.js';
import type { EvidenceService } from './evidence.js';

export type AiAudience = 'document-ai' | 'damage-ai';
export interface AiTarget { origin: string; key: string }
export interface AiProxyOptions { targets: Partial<Record<AiAudience, AiTarget>>; fetch?: typeof fetch }

export function serviceToken(key: string, audience: AiAudience, uid: string, method: string, path: string, body: Buffer, sessionHash?: string) {
  const now = Math.floor(Date.now() / 1000);
  const payload = Buffer.from(JSON.stringify({ aud: audience, sub: uid, iat: now, exp: now + 30,
    jti: randomUUID(), method, path, sha256: createHash('sha256').update(body).digest('hex'),
    ...(sessionHash ? { session_sha256: sessionHash } : {}) })).toString('base64url');
  return `${payload}.${createHmac('sha256', key).update(payload).digest('base64url')}`;
}

export function aiTargets(env = process.env): AiProxyOptions {
  const targets: AiProxyOptions['targets'] = {};
  for (const [audience, prefix, port] of [['document-ai', 'DOCUMENT_AI', 5050], ['damage-ai', 'DAMAGE_AI', 5051]] as const) {
    const key = env[`${prefix}_SERVICE_KEY`];
    if (!key) continue; // Missing credentials never fall back to an unauthenticated call.
    const origin = env[`${prefix}_ORIGIN`] ?? `http://127.0.0.1:${port}`;
    const url = new URL(origin);
    if (key.length < 32 || url.protocol !== 'http:' || url.hostname !== '127.0.0.1'
      || url.port !== String(port) || url.pathname !== '/' || url.username || url.password || url.search || url.hash) {
      throw new Error('Unsafe AI service configuration');
    }
    targets[audience] = { origin: url.origin, key };
  }
  if (targets['document-ai'] && targets['damage-ai'] && targets['document-ai'].key === targets['damage-ai'].key) {
    throw new Error('AI services require distinct credentials');
  }
  return { targets };
}

// Opaque multipart forwarding preserves Python validation/classification and models.
// Destinations and paths are fixed here; callers cannot supply a URL or a user identity.
export function registerAiRoutes(app: FastifyInstance, auth: AuthService | undefined, options: AiProxyOptions, evidence?: EvidenceService) {
  const identities = new WeakMap<FastifyRequest, { uid: string; sessionHash?: string }>();
  let inFlight = 0;
  const admitted = new WeakSet<FastifyRequest>();
  const last = new Map<string, number>();
  app.addContentTypeParser(/^multipart\/form-data(?:;.*)?$/, { parseAs: 'buffer', bodyLimit: 28 * 1024 * 1024 }, (_req, body, done) => done(null, body));
  app.addHook('onResponse', async request => { if (admitted.delete(request)) inFlight--; });
  const routes = [
    ['POST', '/ai/documents/api/documents/extract', 'document-ai', '/api/documents/extract'],
    ['POST', '/ai/damage/api/predict', 'damage-ai', '/api/predict'],
    ['GET', '/ai/damage/api/classes', 'damage-ai', '/api/classes'],
    ['GET', '/ai/damage/api/results/:requestId/:filename', 'damage-ai', 'results'],
    ['POST', '/ai/damage/constats/:constatId/evidence/:scanId', 'damage-ai', 'linked-predict'],
    ['GET', '/ai/damage/constats/:constatId/evidence/:scanId/annotation', 'damage-ai', 'linked-annotation']
  ] as const;
  for (const [method, url, audience, upstream] of routes) app.route({
    method, url, bodyLimit: 28 * 1024 * 1024,
    errorHandler: (error, _request, reply) => {
      const status = error.statusCode && error.statusCode >= 400 && error.statusCode < 500 ? error.statusCode : 503;
      return reply.code(status).send({ code: status < 500 ? 'INVALID_AI_REQUEST' : 'AI_UNAVAILABLE' });
    },
    schema: { querystring: { type: 'object', additionalProperties: false, properties: upstream === 'linked-annotation'
      ? { ownerUid: { type: 'string', pattern: '^[A-Za-z0-9_-]{1,128}$' } } : {} },
      ...(upstream === 'results' ? { params: { type: 'object', additionalProperties: false, required: ['requestId', 'filename'], properties: {
        requestId: { type: 'string', pattern: '^[A-Za-z0-9_-]{1,128}$' },
        filename: { type: 'string', pattern: '^[A-Za-z0-9_-]{1,160}\\.(jpg|jpeg|png|webp)$' }
      } } } : {}),
      ...(upstream.startsWith('linked-') ? { params: { type: 'object', additionalProperties: false,
        required: ['constatId', 'scanId'], properties: {
          constatId: { type: 'string', pattern: '^[A-Za-z0-9_-]{1,128}$' },
          scanId: { type: 'string', pattern: '^[A-Za-z0-9_-]{1,128}$' }
        } } } : {}),
      ...(upstream === 'linked-predict' ? { body: { type: 'object', additionalProperties: false,
        properties: { ...Object.fromEntries(['make', 'model', 'year', 'region', 'conf', 'label'].map(key => [key, { type: 'string', maxLength: 160 }])), vin_prefix: { type: 'string', pattern: '^[A-HJ-NPR-Z0-9]{8}[*][A-HJ-NPR-Z0-9]{2}$' } } } } : {}) },
    onRequest: async (request, reply) => {
      reply.header('cache-control', 'no-store');
      const token = /^Bearer ([A-Za-z0-9_-]{43})$/.exec(request.headers.authorization ?? '')?.[1];
      if (!auth || !token) return reply.code(401).send({ code: 'AUTH_REQUIRED' });
      try {
        const user = await auth.me(token);
        if (user.role !== 'user') return reply.code(403).send({ code: 'FORBIDDEN' });
        identities.set(request, { uid: user.uid, sessionHash: audience === 'document-ai'
          ? createHash('sha256').update(token).digest('hex') : undefined });
        if (method === 'POST') {
          const now = Date.now();
          for (const [uid, at] of last) if (now - at > 60_000) last.delete(uid);
          if (inFlight >= 4 || now - (last.get(user.uid) ?? 0) < 1000 || last.size >= 10_000) {
            return reply.code(429).header('retry-after', '1').send({ code: 'AI_BUSY' });
          }
          last.set(user.uid, now); inFlight++; admitted.add(request);
        }
      } catch { return reply.code(401).send({ code: 'AUTH_REQUIRED' }); }
    },
    handler: async (request, reply) => {
      const identity = identities.get(request)!;
      const params = request.params as { requestId: string; filename: string; constatId: string; scanId: string };
      if (upstream === 'linked-annotation') {
        if (!evidence) return reply.code(503).send({ code: 'AI_NOT_CONFIGURED' });
        const { ownerUid = identity.uid } = request.query as { ownerUid?: string };
        try {
          const saved = await evidence.read(ownerUid, params.constatId, params.scanId, identity.uid, true);
          return reply.type(saved.resource.contentType).send(saved.bytes);
        } catch (error) {
          if (error instanceof ConstatError && error.statusCode === 404) return reply.code(404).send({ code: 'NOT_FOUND' });
          return reply.code(503).send({ code: 'AI_UNAVAILABLE' });
        }
      }
      const target = options.targets[audience];
      if (!target) return reply.code(503).send({ code: 'AI_NOT_CONFIGURED' });
      try {
        const path = upstream === 'results' ? `/api/results/${params.requestId}/${params.filename}`
          : upstream === 'linked-predict' ? '/api/predict' : upstream;
        let body = Buffer.isBuffer(request.body) ? request.body : Buffer.alloc(0);
        let contentType = request.headers['content-type'];
        let sourceHash: string | undefined;
        if (upstream === 'linked-predict') {
          if (!evidence?.recordDamageAnalysis) return reply.code(503).send({ code: 'AI_NOT_CONFIGURED' });
          const original = await evidence.read(identity.uid, params.constatId, params.scanId);
          sourceHash = original.resource.sha256;
          const form = new FormData();
          const extension = { 'image/jpeg': 'jpg', 'image/webp': 'webp', 'image/png': 'png' }[original.resource.contentType];
          if (!extension) return reply.code(422).send({ code: 'INVALID_FILE' });
          form.append('images', new Blob([new Uint8Array(original.bytes)], { type: original.resource.contentType }), `photo.${extension}`);
          for (const [key, value] of Object.entries(request.body as Record<string, string>)) {
            if (key !== 'label') form.append(key, value);
          }
          const encoded = new Request('http://127.0.0.1', { method: 'POST', body: form });
          body = Buffer.from(await encoded.arrayBuffer());
          contentType = encoded.headers.get('content-type')!;
        }
        if (method === 'POST' && !body.length) return reply.code(400).send({ code: 'IMAGE_REQUIRED' });
        const token = serviceToken(target.key, audience, identity.uid, method, path, body, identity.sessionHash);
        const response = await (options.fetch ?? fetch)(`${target.origin}${path}`, {
          method, redirect: 'error', signal: AbortSignal.timeout(180_000),
          headers: { authorization: `Bearer ${token}`, ...(method === 'POST' ? { 'content-type': contentType! } : {}) },
          ...(method === 'POST' ? { body: new Uint8Array(body) } : {})
        });
        const chunks: Buffer[] = []; let length = 0;
        for await (const chunk of response.body ?? []) {
          length += chunk.length;
          if (length > 32 * 1024 * 1024) throw new Error('AI response too large');
          chunks.push(Buffer.from(chunk));
        }
        // Only expected business errors are passed through. Never leak provider credentials/errors.
        const status = response.status;
        const type = response.headers.get('content-type')?.split(';')[0] ?? '';
        if (status >= 500 || status === 401 || status === 403) {
          if (audience === 'document-ai' && status === 504 && type === 'application/json') {
            const { code } = JSON.parse(Buffer.concat(chunks).toString('utf8'));
            if (code === 'LOCAL_VISION_TIMEOUT' || code === 'PROVIDER_TIMEOUT') {
              return reply.code(504).send({ code });
            }
          }
          return reply.code(503).send({ code: 'AI_UNAVAILABLE' });
        }
        if (!['application/json', 'image/jpeg', 'image/png', 'image/webp'].includes(type)) throw new Error('Unexpected AI response');
        const bytes = Buffer.concat(chunks);
        if (type === 'application/json' && audience === 'damage-ai') {
          const result = JSON.parse(bytes.toString('utf8'));
          if (sourceHash && status === 200 && evidence?.recordDamageAnalysis) {
            const item = result.results?.[0];
            const file = item?.annotated_image_url;
            const requestId = result.request_id;
            if (result.success !== true || result.results?.length !== 1 ||
              typeof requestId !== 'string' || !/^[a-f0-9]{32}$/.test(requestId) ||
              typeof file !== 'string' || !file.startsWith(`/api/results/${requestId}/`) ||
              !/^\/api\/results\/[a-f0-9]{32}\/[A-Za-z0-9_-]{1,160}\.jpg$/.test(file)) {
              throw new Error('Invalid annotation result');
            }
            const authorization = serviceToken(target.key, audience, identity.uid, 'GET', file, Buffer.alloc(0));
            const image = await (options.fetch ?? fetch)(target.origin + file, {
              redirect: 'error', signal: AbortSignal.timeout(10000), headers: { authorization: `Bearer ${authorization}` },
            });
            if (!image.ok || image.headers.get('content-type')?.split(';')[0] !== 'image/jpeg') {
              throw new Error('Annotation unavailable');
            }
            const annotation: Buffer[] = [];
            let length = 0;
            for await (const chunk of image.body ?? []) {
              length += chunk.length;
              if (length > 8 * 1024 * 1024) throw new Error('Annotation too large');
              annotation.push(Buffer.from(chunk));
            }
            const estimate = item.cost_estimation;
            const linkedPath = `/ai/damage/constats/${params.constatId}/evidence/${params.scanId}/annotation?ownerUid=${identity.uid}`;
            item.annotated_image_url = linkedPath;
            await evidence.recordDamageAnalysis(identity.uid, params.constatId, params.scanId, {
              requestId, sourceHash, annotation: Buffer.concat(annotation), metadata: {
                label: (request.body as { label?: string }).label,
                analysisStatus: 'completed', damageDetected: result.damage_detected,
                totalDetections: result.total_detections, detectedImagesCount: result.detected_images_count,
                costEstimation: estimate ? { ...estimate, total: estimate.recommended_total } : undefined,
                annotatedImageUrl: linkedPath, results: [item], prediction: result,
              },
            });
            return reply.code(status).send(result);
          }
          const rewrite = (value: unknown): unknown => {
            if (Array.isArray(value)) return value.map(rewrite);
            if (!value || typeof value !== 'object') return value;
            return Object.fromEntries(Object.entries(value).map(([key, child]) => [key,
              key === 'annotated_image_url' && typeof child === 'string' && /^\/api\/results\/[A-Za-z0-9_/-]+\.(jpg|jpeg|png|webp)$/.test(child)
                ? `/ai/damage${child}` : rewrite(child)]));
          };
          return reply.code(status).send(rewrite(result));
        }
        return reply.code(status).type(type).send(bytes);
      } catch (error) {
        if (error instanceof ConstatError && [404, 409].includes(error.statusCode)) {
          return reply.code(error.statusCode).send({ code: 'EVIDENCE_NOT_EDITABLE' });
        }
        return reply.code(503).send({ code: 'AI_UNAVAILABLE' });
      }
    }
  });
}
