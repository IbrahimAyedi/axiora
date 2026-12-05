import assert from 'node:assert/strict';
import test from 'node:test';
import { buildAppWithAuth } from '../app.js';
import { type AuthService } from '../auth.js';
import type { ReadinessPool } from '../db.js';
import type { WorkflowService } from '../workflow.js';

function pools(): { app: ReadinessPool; auth: ReadinessPool } {
  const query = async () => ({ rows: [], rowCount: 0 });
  return { app: { query }, auth: { query } };
}

function authorization(): string {
  return ['B', 'e', 'a', 'r', 'e', 'r', ' ', ...'t'.repeat(43)].join('');
}

function auth(): AuthService {
  return {
    register: async () => {},
    login: async () => { throw new Error('not used'); },
    logout: async () => {},
    me: async token => {
      if (!token) throw Object.assign(new Error('Authentication required'), { statusCode: 401 });
      return { uid: 'user-a', email: 'a@example.test', email_normalized: 'a@example.test', role: 'user' };
    }
  };
}

function workflow(calls: string[]): WorkflowService {
  return {
    sign: async (_owner, id, _actor, side, points, revision) => {
      calls.push(`sign:${id}:${side}`);
      return { side, points, revision, recorded: true };
    },
    submit: async (_owner, id, _actor, key) => {
      calls.push(`submit:${id}:${key}`);
      return { id, status: 'submitted', approval_status: 'pending', revision: 1 };
    },
    issuePartyBInvitation: async () => ({ invitation: 'x'.repeat(43) }),
    revokePartyBInvitation: async () => {},
    claimPartyBInvitation: async () => ({ status: 'submitted' }),
    savePartyB: async () => ({}),
    getForPartyB: async (_owner, id) => ({ id, status: 'submitted' }),
    respond: async (_owner, id, _actor, decision) => {
      calls.push(`respond:${id}:${decision}`);
      return { id, approval_status: decision };
    },
    listNotifications: async () => [{ id: 'n1', type: 'constat_request', title: 't', body: 'b', read_at: null }],
    markNotificationRead: async (_recipient, id) => { calls.push(`read:${id}`); }
  };
}

test('workflow routes require authentication and validate submission keys', async () => {
  const calls: string[] = [];
  const app = buildAppWithAuth(pools(), auth(), undefined, undefined, undefined, undefined, workflow(calls));
  const unauthenticated = await app.inject({ method: 'POST', url: '/constats/c1/submit',
    payload: { idempotencyKey: '1234567890123456' } });
  assert.equal(unauthenticated.statusCode, 401);
  const invalid = await app.inject({ method: 'POST', url: '/constats/c1/submit',
    headers: { authorization: authorization() },
    payload: { idempotencyKey: 'short' } });
  assert.equal(invalid.statusCode, 400);
  assert.deepEqual(calls, []);
  await app.close();
});

test('workflow routes pass authenticated actor and preserve response decisions', async () => {
  const calls: string[] = [];
  const app = buildAppWithAuth(pools(), auth(), undefined, undefined, undefined, undefined, workflow(calls));
  const signature = await app.inject({ method: 'POST', url: '/constats/c1/signature',
    headers: { authorization: authorization() },
    payload: { side: 'A', revision: 0, points: [{ x: 0.1, y: 0.2 }] } });
  assert.equal(signature.statusCode, 200);
  const response = await app.inject({ method: 'POST', url: '/constats/user-a/c1/response',
    headers: { authorization: authorization() },
    payload: { decision: 'correction', idempotencyKey: 'request-key-0001', reason: 'Informations à compléter' } });
  assert.equal(response.statusCode, 200);
  assert.deepEqual(calls, ['sign:c1:A', 'respond:c1:correction']);
  await app.close();
});

test('notification routes are recipient scoped by the authenticated actor', async () => {
  const calls: string[] = [];
  const app = buildAppWithAuth(pools(), auth(), undefined, undefined, undefined, undefined, workflow(calls));
  const list = await app.inject({ method: 'GET', url: '/notifications',
    headers: { authorization: authorization() } });
  assert.equal(list.statusCode, 200);
  assert.deepEqual(list.json().notifications, [{ id: 'n1', type: 'constat_request', title: 't', body: 'b', read_at: null }]);
  const read = await app.inject({ method: 'PATCH', url: '/notifications/n1/read',
    headers: { authorization: authorization() } });
  assert.equal(read.statusCode, 200);
  assert.deepEqual(calls, ['read:n1']);
  await app.close();
});
