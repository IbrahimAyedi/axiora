import assert from 'node:assert/strict';
import test from 'node:test';
import { buildAppWithAuth } from '../app.js';
import { AuthError, type AuthService } from '../auth.js';
import type { EvidenceResource, EvidenceService } from '../evidence.js';

const readiness = { query: async () => ({ rowCount: 1 }) };
const headers = { authorization: `Bearer ${'t'.repeat(43)}` };
const resource: EvidenceResource = {
  version: 1,
  constatId: 'constat-1',
  storageProvider: 'local',
  storageKey: 'constat_evidence/v1/user-a/constat-1/scan-1/original',
  contentType: 'image/png',
  sha256: 'a'.repeat(64),
  byteLength: 8
};

function setup() {
  let uid = 'user-a';
  const auth: AuthService = {
    register: async () => {},
    login: async () => { throw new Error('unused'); },
    logout: async () => {},
    me: async token => {
      if (token !== 't'.repeat(43)) throw new AuthError(401, 'Authentication required');
      return { uid, role: 'user', email: '', email_normalized: '' };
    }
  };
  const calls: Array<{ owner: string; constatId: string }> = [];
  const evidence: EvidenceService = {
    upload: async (owner, constatId) => {
      calls.push({ owner, constatId });
      return resource;
    },
    read: async () => ({ resource, bytes: Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]) })
  };
  const app = buildAppWithAuth({ app: readiness, auth: readiness }, auth, undefined, undefined, undefined, evidence);
  return { app, calls, setUid: (value: string) => { uid = value; } };
}

test('evidence routes require an authenticated user and preserve owner context', async t => {
  const fixture = setup();
  t.after(() => fixture.app.close());
  const denied = await fixture.app.inject({ method: 'POST', url: '/constats/constat-1/evidence', payload: {} });
  assert.equal(denied.statusCode, 401);
  const accepted = await fixture.app.inject({
    method: 'POST',
    url: '/constats/constat-1/evidence',
    headers,
    payload: {
      scanId: 'scan-1',
      scanType: 'vehicle_photo',
      purpose: 'photo',
      position: 0,
      contentType: 'image/png',
      base64: 'iVBORw0KGgo='
    }
  });
  assert.equal(accepted.statusCode, 201, accepted.body);
  assert.deepEqual(fixture.calls, [{ owner: 'user-a', constatId: 'constat-1' }]);
});

test('evidence routes reject invalid content metadata before the service', async t => {
  const fixture = setup();
  t.after(() => fixture.app.close());
  const response = await fixture.app.inject({
    method: 'POST',
    url: '/constats/constat-1/evidence',
    headers,
    payload: {
      scanId: '../private',
      scanType: 'vehicle_photo',
      purpose: 'photo',
      position: 0,
      contentType: 'application/octet-stream',
      base64: 'not-valid'
    }
  });
  assert.equal(response.statusCode, 400);
  assert.equal(fixture.calls.length, 0);
});

test('evidence read returns binary content without exposing storage paths', async t => {
  const fixture = setup();
  t.after(() => fixture.app.close());
  const response = await fixture.app.inject({
    method: 'GET',
    url: '/constats/constat-1/evidence/scan-1',
    headers
  });
  assert.equal(response.statusCode, 200);
  assert.equal(response.headers['content-type'], 'image/png');
  assert.deepEqual([...response.rawPayload], [137, 80, 78, 71, 13, 10, 26, 10]);
  assert.equal(response.body.includes('.local'), false);
});
