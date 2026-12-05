import assert from 'node:assert/strict';
import test from 'node:test';
import { createAuthService, tokenHash, type AuthClient, type AuthQueryResult } from '../auth.js';

class FakeClient implements AuthClient {
  readonly queries: Array<{ text: string; values?: readonly unknown[] }> = [];
  private readonly responses: Array<AuthQueryResult<Record<string, unknown>>>;

  constructor(...responses: Array<AuthQueryResult<Record<string, unknown>>>) {
    this.responses = responses;
  }

  async query<T = Record<string, unknown>>(text: string, values?: readonly unknown[]): Promise<AuthQueryResult<T>> {
    const parameters = [...text.matchAll(/\$(\d+)/g)].map(match => Number(match[1]));
    if ((values?.length ?? 0) !== Math.max(0, ...parameters)) {
      throw Object.assign(new Error('Parameter arity mismatch'), { code: '08P01' });
    }
    this.queries.push({ text, values });
    const response = this.responses.shift() ?? { rows: [], rowCount: 0 };
    return response as AuthQueryResult<T>;
  }

  released = false;
  release(): void { this.released = true; }
}

function pool(client: FakeClient) {
  return { connect: async () => client };
}

test('registration uses one client transaction and never accepts a role field', async () => {
  const client = new FakeClient(
    { rows: [], rowCount: null },
    { rows: [{ uid: 'uid-1', email: 'user@example.test', email_normalized: 'user@example.test', role: 'user' }], rowCount: 1 },
    { rows: [], rowCount: 1 },
    { rows: [], rowCount: 1 },
    { rows: [], rowCount: 1 }
  );
  const service = createAuthService(pool(client));
  await service.register(' User@Example.Test ', 'a-secure-password');

  assert.equal(client.queries[0].text, 'BEGIN');
  assert.match(client.queries[1].text, /INSERT INTO axiora\.users \(uid, email, email_normalized\)/);
  assert.equal((client.queries[1].values ?? []).length, 2);
  assert.equal((client.queries[1].values ?? [])[1], 'user@example.test');
  assert.match(client.queries[2].text, /INSERT INTO axiora\.auth_credentials/);
  assert.equal(client.queries.at(-1)?.text, 'COMMIT');
  assert.equal(client.queries[1].values?.includes('admin'), false);
});

test('duplicate registration is generic and rolls back', async () => {
  const client = new FakeClient(
    { rows: [], rowCount: null },
    { rows: [], rowCount: 0 }
  );
  const service = createAuthService(pool(client));
  const error = Object.assign(new Error('duplicate'), { code: '23505' });
  const originalQuery = client.query.bind(client);
  client.query = async function query(text, values) {
    if (text.startsWith('INSERT INTO axiora.users')) {
      throw error;
    }
    return originalQuery(text, values);
  };

  await service.register('duplicate@example.test', 'a-secure-password');
  assert.equal(client.queries.at(-1)?.text, 'ROLLBACK');
});

test('login stores only a hash of the generated session token', async () => {
  const argon2 = await import('argon2');
  const passwordHash = await argon2.hash('a-secure-password', { type: argon2.argon2id });
  const client = new FakeClient(
    {
      rows: [{
        uid: 'uid-1',
        email: 'user@example.test',
        email_normalized: 'user@example.test',
        role: 'user',
        account_status: 'active',
        auth_version: 1,
        password_hash: passwordHash
      }],
      rowCount: 1
    },
    { rows: [], rowCount: 1 }
  );
  const service = createAuthService(pool(client));
  const result = await service.login('user@example.test', 'a-secure-password');

  assert.notEqual(result.token, client.queries[1].values?.[2]);
  assert.equal(client.queries[1].values?.[2], tokenHash(result.token));
});

test('invalid login does not reveal whether the account exists', async () => {
  const client = new FakeClient({ rows: [], rowCount: 0 });
  const service = createAuthService(pool(client));
  await assert.rejects(
    () => service.login('missing@example.test', 'wrong-password'),
    { message: 'Invalid credentials', statusCode: 401 }
  );
});

test('ordinary login rejects an admin account instead of bypassing MFA scope', async () => {
  const client = new FakeClient({
    rows: [{
      uid: 'admin-1',
      email: 'admin@example.test',
      email_normalized: 'admin@example.test',
      role: 'admin',
      account_status: 'active',
      auth_version: 1,
      password_hash: 'not-used'
    }],
    rowCount: 1
  });
  const service = createAuthService(pool(client));
  await assert.rejects(
    () => service.login('admin@example.test', 'a-secure-password'),
    { message: 'Invalid credentials', statusCode: 401 }
  );
});

test('expired or revoked sessions are rejected by the database predicate', async () => {
  const client = new FakeClient({ rows: [], rowCount: 0 });
  const service = createAuthService(pool(client));
  await assert.rejects(() => service.me('session-token'), { message: 'Authentication required' });
  assert.match(client.queries[0].text, /expires_at > clock_timestamp\(\)/);
  assert.match(client.queries[0].text, /revoked_at IS NULL/);
});

test('logout revokes by hash and never sends the raw token to SQL', async () => {
  const client = new FakeClient({ rows: [], rowCount: 1 });
  const service = createAuthService(pool(client));
  await service.logout('session-token');
  assert.equal(client.queries[0].values?.[0], tokenHash('session-token'));
  assert.equal(client.queries[0].values?.includes('session-token'), false);
});


test('SQL-aware test client rejects the original over-bound statement', async () => {
  const client = new FakeClient();
  await assert.rejects(() => client.query(
    'INSERT INTO axiora.users (uid,email,email_normalized) VALUES ($1,$2,$2)', ['id', 'email', 'email']
  ), { code: '08P01' });
});

for (const failingStatement of ['auth_credentials', 'COMMIT']) {
  test(`registration rolls back and releases on ${failingStatement} failure`, async () => {
    const client = new FakeClient(
      { rows: [], rowCount: null },
      { rows: [{ uid: 'id', email: 'a@example.test', email_normalized: 'a@example.test', role: 'user' }], rowCount: 1 },
      { rows: [], rowCount: 1 }
    );
    const original = client.query.bind(client);
    client.query = async (text, values) => {
      if (text.includes(failingStatement)) throw new Error('SQL failure');
      return original(text, values);
    };
    await assert.rejects(() => createAuthService(pool(client)).register('a@example.test', 'a-secure-password'),
      { statusCode: 500, message: 'Registration unavailable' });
    assert.equal(client.queries.at(-1)?.text, 'ROLLBACK');
    assert.equal(client.released, true);
    assert.equal(client.queries.some(q => q.text.includes('auth_sessions')), false);
  });
}

test('registration connects once and rolls back if default role is unexpected', async () => {
  const client = new FakeClient({ rows: [], rowCount: null }, {
    rows: [{ uid: 'id', role: 'admin' }], rowCount: 1
  });
  let connections = 0;
  const service = createAuthService({ connect: async () => { connections++; return client; } });
  await assert.rejects(() => service.register('a@example.test', 'a-secure-password'), { statusCode: 500 });
  assert.equal(connections, 1);
  assert.equal(client.queries.at(-1)?.text, 'ROLLBACK');
  assert.equal(client.released, true);
});

for (const kind of ['absent', 'wrong-password', 'disabled', 'admin', 'corrupt']) {
  test(`login ${kind} performs password work and returns the same public error`, async () => {
    const record = {
      uid: 'id', email: 'a@example.test', email_normalized: 'a@example.test',
      role: kind === 'admin' ? 'admin' : 'user',
      account_status: kind === 'disabled' ? 'disabled' : 'active',
      auth_version: 1, password_hash: kind === 'corrupt' ? 'corrupt' : 'stored'
    };
    const client = new FakeClient({ rows: kind === 'absent' ? [] : [record], rowCount: kind === 'absent' ? 0 : 1 });
    const verifications: string[] = [];
    const service = createAuthService(pool(client), {
      hash: async () => 'dummy',
      verify: async hash => { verifications.push(hash); if (hash === 'corrupt') throw new Error(); return false; }
    });
    await assert.rejects(() => service.login(' A@Example.Test ', 'wrong-password'),
      { statusCode: 401, message: 'Invalid credentials' });
    const expected = kind === 'wrong-password' ? ['stored'] : kind === 'corrupt' ? ['corrupt', 'dummy'] : ['dummy'];
    assert.deepEqual(verifications, expected);
    assert.equal(client.queries.length, 1);
    assert.equal(client.queries[0].values?.[0], 'a@example.test');
  });
}

test('missing account consumes real Argon2 work, not a fake successful dummy', async () => {
  const argon2 = await import('argon2');
  let checked = false;
  const service = createAuthService(pool(new FakeClient({ rows: [], rowCount: 0 })), {
    hash: password => argon2.hash(password, { type: argon2.argon2id }),
    verify: async (hash, password) => { checked = true; return argon2.verify(hash, password); }
  });
  await assert.rejects(() => service.login('missing@example.test', 'wrong-password'), { statusCode: 401 });
  assert.equal(checked, true);
});

for (const password of ['', 'x'.repeat(129)]) {
  test(`login rejects password length ${password.length} before querying`, async () => {
    const client = new FakeClient();
    await assert.rejects(() => createAuthService(pool(client)).login('a@example.test', password),
      { statusCode: 401, message: 'Invalid credentials' });
    assert.equal(client.queries.length, 0);
  });
}

for (const change of [{ account_status: 'disabled' }, { role: 'admin' }, { user_auth_version: 2 }]) {
  test(`me rejects disallowed session attributes ${Object.keys(change)[0]}`, async () => {
    const client = new FakeClient({ rows: [{
      uid: 'id', email: 'a@example.test', email_normalized: 'a@example.test', role: 'user',
      account_status: 'active', session_auth_version: 1, user_auth_version: 1, ...change
    }], rowCount: 1 });
    await assert.rejects(() => createAuthService(pool(client)).me('synthetic-token'), { statusCode: 401 });
    assert.equal(client.released, true);
  });
}


test('new credentials use the pinned Argon2id work factors and verify correctly', async () => {
  const argon2 = await import('argon2');
  const client = new FakeClient({rows: [], rowCount: null}, {
    rows: [{uid: 'id', email: 'a@example.test', email_normalized: 'a@example.test', role: 'user'}], rowCount: 1
  }, {rows: [], rowCount: 1}, {rows: [], rowCount: null});
  await createAuthService(pool(client)).register('a@example.test', 'a-secure-password');
  const hash = client.queries[2].values?.[1];
  assert.equal(typeof hash === 'string' && hash.startsWith('$argon2id$v=19$m=65536,t=3,p=4$'), true);
  assert.equal(await argon2.verify(hash as string, 'a-secure-password'), true);
  assert.equal(await argon2.verify(hash as string, 'wrong-password'), false);
});

test('SQL-looking email stays a bound value and malformed email errors are generic on login', async () => {
  const client = new FakeClient({ rows: [], rowCount: 0 });
  const service = createAuthService(pool(client));
  const email = "x'--@example.test";
  await assert.rejects(() => service.login(email, 'wrong-password'), { statusCode: 401 });
  assert.equal(client.queries[0].text.includes(email), false);
  assert.equal(client.queries[0].values?.[0], email);
  await assert.rejects(() => service.login('invalid', 'wrong-password'),
    { statusCode: 401, message: 'Invalid credentials' });
});


test('failed rollback discards the client rather than returning an open transaction to the pool', async () => {
  let discarded = false;
  const service = createAuthService({ connect: async () => ({
    query: async () => { throw new Error('connection failure'); },
    release: error => { discarded = error instanceof Error; }
  }) });
  await assert.rejects(() => service.register('a@example.test', 'a-secure-password'), {statusCode: 500});
  assert.equal(discarded, true);
});
