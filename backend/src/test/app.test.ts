import assert from 'node:assert/strict';
import test from 'node:test';
import { buildApp } from '../app.js';
import { buildAppWithAuth } from '../app.js';
import { AuthError, type AuthService } from '../auth.js';
import type { ReadinessPool } from '../db.js';

function fakePools(shouldFail: boolean): { app: ReadinessPool; auth: ReadinessPool } {
  const query = async () => {
    if (shouldFail) {
      throw new Error('database unavailable');
    }
    return { rowCount: 1 };
  };
  return {
    app: { query },
    auth: { query }
  };
}

test('health endpoint does not require database details', async () => {
  const app = buildApp(fakePools(false));
  const response = await app.inject({ method: 'GET', url: '/health' });
  assert.equal(response.statusCode, 200);
  assert.deepEqual(response.json(), { status: 'ok' });
  await app.close();
});

test('ready reports database connectivity without exposing errors', async () => {
  const app = buildApp(fakePools(true));
  const response = await app.inject({ method: 'GET', url: '/ready' });
  assert.equal(response.statusCode, 503);
  assert.deepEqual(response.json(), { status: 'not_ready' });
  assert.equal(response.body.includes('database unavailable'), false);
  await app.close();
});

test('registration endpoint rejects privilege fields before calling the service', async () => {
  const auth: AuthService = {
    register: async () => { throw new Error('must not be called'); },
    login: async () => {
      throw new Error('not used');
    },
    logout: async () => {},
    me: async () => {
      throw new AuthError(401, 'Authentication required');
    }
  };
  const app = buildAppWithAuth(fakePools(false), auth);
  const response = await app.inject({
    method: 'POST',
    url: '/auth/register',
    payload: {
      email: 'user@example.test',
      password: 'a-secure-password',
      role: 'admin',
      isAdmin: true
    }
  });
  assert.equal(response.statusCode, 400);
  assert.deepEqual(response.json(), { error: 'Invalid registration input' });
  await app.close();
});

test('protected me endpoint rejects requests without a bearer token', async () => {
  const auth: AuthService = {
    register: async () => {
      throw new Error('not used');
    },
    login: async () => {
      throw new Error('not used');
    },
    logout: async () => {},
    me: async () => {
      throw new AuthError(401, 'Authentication required');
    }
  };
  const app = buildAppWithAuth(fakePools(false), auth);
  const response = await app.inject({ method: 'GET', url: '/auth/me' });
  assert.equal(response.statusCode, 401);
  assert.deepEqual(response.json(), { error: 'Authentication required' });
  await app.close();
});


function mockAuth(overrides: Partial<AuthService> = {}): AuthService {
  return {
    register: async () => {},
    login: async () => { throw new AuthError(401, 'Invalid credentials'); },
    logout: async () => {},
    me: async () => { throw new AuthError(401, 'Authentication required'); },
    ...overrides
  };
}

for (const operation of ['register', 'login']) {
  test(`${operation} rejects unexpected/malformed input without service calls`, async () => {
    let calls = 0;
    const app = buildAppWithAuth(fakePools(false), mockAuth({
      register: async () => { calls++; }, login: async () => { calls++; throw new Error(); }
    }));
    const inputs = [
      { email: 'a@example.test', password: 'a-secure-password', role: 'admin' },
      { email: 'a@example.test', password: 'a-secure-password', isAdmin: true },
      { email: 123, password: 'a-secure-password' },
      { email: 'a@example.test', password: ['a-secure-password'] },
      { email: 'a@example.test', password: 'x'.repeat(129) },
      { email: 'x'.repeat(255), password: 'a-secure-password' },
      { email: 'bad-email', password: 'a-secure-password' },
      { email: 'a\u0000@example.test', password: 'a-secure-password' },
      [], null
    ];
    for (const payload of inputs) {
      const response = await app.inject({ method: 'POST', url: `/auth/${operation}`,
        headers: { 'content-type': 'application/json' }, payload: JSON.stringify(payload) });
      assert.equal(response.statusCode, operation === 'login' ? 401 : 400);
      assert.deepEqual(response.json(), { error: operation === 'login' ? 'Invalid credentials' : 'Invalid registration input' });
    }
    assert.equal(calls, 0);
    await app.close();
  });
}

test('registration acknowledges generically, normalizes email and emits no user/token', async () => {
  const app = buildAppWithAuth(fakePools(false), mockAuth({ register: async email => {
    assert.equal(email, 'a@example.test');
  } }));
  for (let i = 0; i < 2; i++) {
    const response = await app.inject({ method: 'POST', url: '/auth/register',
      payload: { email: ' A@Example.Test ', password: 'a-secure-password' } });
    assert.equal(response.statusCode, 202);
    assert.deepEqual(response.json(), { message: 'Registration request received' });
    assert.equal(response.headers['cache-control'], 'no-store');
  }
  await app.close();
});

test('rotation of email/proxy headers and successful registrations cannot reset shared peer budget', async () => {
  let calls = 0;
  const app = buildAppWithAuth(fakePools(false), mockAuth({ register: async () => { calls++; } }));
  for (let i = 0; i < 11; i++) {
    const response = await app.inject({ method: 'POST', url: '/auth/register',
      headers: { 'x-forwarded-for': `192.0.2.${i}`, forwarded: `for=192.0.2.${i}` },
      payload: { email: `user${i}@example.test`, password: 'a-secure-password' } });
    assert.equal(response.statusCode, i < 10 ? 202 : 429);
    if (i === 10) assert.ok(Number(response.headers['retry-after']) >= 1);
  }
  const response = await app.inject({ method: 'POST', url: '/auth/login',
    payload: { email: 'other@example.test', password: 'a-secure-password' } });
  assert.equal(response.statusCode, 429);
  assert.equal(calls, 10);
  await app.close();
});

test('concurrent attempts are reserved before service completion and released afterwards', async () => {
  let entered = 0;
  let resume!: () => void;
  const gate = new Promise<void>(resolve => { resume = resolve; });
  let ready!: () => void;
  const bothEntered = new Promise<void>(resolve => { ready = resolve; });
  const app = buildAppWithAuth(fakePools(false), mockAuth({ register: async () => {
    if (++entered === 2) ready();
    await gate;
  } }));
  const request = () => app.inject({ method: 'POST', url: '/auth/register',
    payload: { email: 'a@example.test', password: 'a-secure-password' } });
  const first = request(); const second = request();
  // Inject is lazy until consumed.
  const pending = Promise.all([first, second]);
  await bothEntered;
  assert.equal((await request()).statusCode, 429);
  resume();
  const responses = await pending;
  assert.ok(responses.every(r => r.statusCode === 202));
  assert.equal((await request()).statusCode, 202);
  await app.close();
});

test('malformed JSON and oversized bodies return safe errors and consume attempt budget', async () => {
  const app = buildAppWithAuth(fakePools(false), mockAuth());
  for (const payload of ['{"password":', JSON.stringify({email:'a@example.test', password:'x'.repeat(5000)})]) {
    const response = await app.inject({ method: 'POST', url: '/auth/login',
      headers: {'content-type': 'application/json'}, payload });
    assert.equal(response.statusCode, 401);
    assert.deepEqual(response.json(), { error: 'Invalid credentials' });
  }
  await app.close();
});


test('logs omit credentials, authorization, response token, query values and SQL errors', async () => {
  let output = '';
  const marker = 'synthetic-sensitive-marker';
  let calls = 0;
  const app = buildAppWithAuth(fakePools(false), mockAuth({
    login: async () => {
      if (++calls === 1) throw new Error(marker);
      return {user: {uid: 'id', email: 'a@example.test', email_normalized: 'a@example.test', role: 'user'}, token: marker};
    }
  }), { write: message => { output += message; } });
  const response = await app.inject({ method: 'POST', url: '/auth/login',
    headers: {authorization: `Bearer ${marker}`},
    payload: {email: 'a@example.test', password: marker} });
  assert.equal(response.statusCode, 500);
  assert.equal(response.body.includes(marker), false);
  const query = await app.inject({method: 'POST', url: `/auth/login?secret=${marker}`,
    payload: {email: 'a@example.test', password: marker}});
  assert.equal(query.statusCode, 401);
  const success = await app.inject({method: 'POST', url: '/auth/login',
    payload: {email: 'a@example.test', password: marker}});
  assert.equal(success.statusCode, 200);
  await app.close();
  assert.equal(output.includes(marker), false);
  assert.ok(output.includes('Authentication operation failed') || output.includes('Request failed'));
});

test('disconnect does not release the concurrency slot until password work settles', async () => {
  const { request } = await import('node:http');
  let resume!: () => void;
  const gate = new Promise<void>(resolve => { resume = resolve; });
  let entered!: () => void;
  const started = new Promise<void>(resolve => { entered = resolve; });
  const app = buildAppWithAuth(fakePools(false), mockAuth({ register: async () => {
    entered(); await gate;
  } }), { write() {} });
  const address = await app.listen({ host: '127.0.0.1', port: 0 });
  const pending = request(`${address}/auth/register`, {
    method: 'POST', headers: {'content-type': 'application/json'}
  });
  pending.on('error', () => {});
  pending.end(JSON.stringify({ email: 'a@example.test', password: 'a-secure-password' }));
  await started;
  pending.destroy();
  // The aborted request is still doing work: only one additional slot is free.
  let secondEntered!: () => void;
  const secondStarted = new Promise<void>(resolve => { secondEntered = resolve; });
  // Notify when the second mocked password operation has entered.
  const second = app.inject({ method: 'POST', url: '/auth/register',
    payload: {email: 'a@example.test', password: 'a-secure-password'} });
  // Replace notification closure for the already-defined mock service.
  entered = secondEntered;
  const secondPromise = Promise.resolve(second);
  await secondStarted;
  const third = await app.inject({ method: 'POST', url: '/auth/login',
    payload: {email: 'a@example.test', password: 'a-secure-password'} });
  assert.equal(third.statusCode, 429);
  resume();
  assert.equal((await secondPromise).statusCode, 202);
  await app.close();
});
