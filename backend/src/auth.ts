import { createHash, randomBytes, randomUUID } from 'node:crypto';
import argon2 from 'argon2';

const SESSION_TTL_MS = 1000 * 60 * 60 * 24 * 7;
const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const PASSWORD_MIN_LENGTH = 12;

export interface AuthQueryResult<T> {
  readonly rows: T[];
  readonly rowCount: number | null;
}

export interface AuthClient {
  query<T = Record<string, unknown>>(text: string, values?: readonly unknown[]): Promise<AuthQueryResult<T>>;
  release(error?: Error): void;
}

export interface AuthPool {
  connect(): Promise<AuthClient>;
}

export interface UserRecord {
  readonly uid: string;
  readonly email: string;
  readonly email_normalized: string;
  readonly role: string;
}

interface LoginRecord extends UserRecord {
  readonly account_status: string;
  readonly auth_version: number;
  readonly password_hash: string;
}

interface SessionUserRecord {
  readonly uid: string;
  readonly email: string | null;
  readonly email_normalized: string | null;
  readonly role: string;
  readonly account_status: string;
  readonly session_auth_version: number;
  readonly user_auth_version: number;
}

export class AuthError extends Error {
  readonly statusCode: 400 | 401 | 429 | 500;

  constructor(
    statusCode: 400 | 401 | 429 | 500,
    message: string
  ) {
    super(message);
    this.statusCode = statusCode;
    this.name = 'AuthError';
  }
}

export interface AuthService {
  register(email: string, password: string): Promise<void>;
  login(email: string, password: string): Promise<{ user: UserRecord; token: string }>;
  logout(token: string): Promise<void>;
  me(token: string): Promise<UserRecord>;
}

function normalizeEmail(value: unknown): string {
  if (typeof value !== 'string') {
    throw new AuthError(400, 'Invalid registration input');
  }
  const normalized = value.trim().toLowerCase();
  if (value.length > 254 || /[\u0000-\u001f\u007f]/.test(value) || !EMAIL_PATTERN.test(normalized)) {
    throw new AuthError(400, 'Invalid registration input');
  }
  return normalized;
}

function validatePassword(value: unknown): string {
  if (typeof value !== 'string' || value.length < PASSWORD_MIN_LENGTH || value.length > 128) {
    throw new AuthError(400, 'Invalid registration input');
  }
  return value;
}

function tokenHash(token: string): string {
  return createHash('sha256').update(token, 'utf8').digest('hex');
}

function newSession(): { token: string; hash: string; id: string; expiresAt: Date } {
  const token = randomBytes(32).toString('base64url');
  return {
    token,
    hash: tokenHash(token),
    id: randomUUID(),
    expiresAt: new Date(Date.now() + SESSION_TTL_MS)
  };
}

function publicUser(record: UserRecord): UserRecord {
  return {
    uid: record.uid,
    email: record.email,
    email_normalized: record.email_normalized,
    role: record.role
  };
}

function isUniqueViolation(error: unknown): boolean {
  return typeof error === 'object' && error !== null && 'code' in error && error.code === '23505';
}

export interface PasswordHasher {
  hash(password: string): Promise<string>;
  verify(hash: string, password: string): Promise<boolean>;
}

const passwords: PasswordHasher = {
  hash: password => argon2.hash(password, {
    type: argon2.argon2id, memoryCost: 65536, timeCost: 3, parallelism: 4, hashLength: 32
  }),
  verify: (hash, password) => argon2.verify(hash, password)
};

export type PreparedRegistration = { email: string; uid: string; passwordHash: string; expiresAt: number };

export function prepareRegistrationPassword(password: string): Promise<string> {
  return passwords.hash(validatePassword(password));
}

export function createAuthService(pool: AuthPool, hasher: PasswordHasher = passwords, allowedRole: 'user' | 'admin' = 'user',
  prepared?: PreparedRegistration): AuthService {
  // Shared fixed-cost dummy credential; no account-dependent hash generation.
  const dummyHash = hasher.hash(randomBytes(32).toString('base64url'));
  // Retain the rejection for callers without causing an unhandled rejection.
  void dummyHash.catch(() => {});
  async function register(emailValue: string, passwordValue: string) {
    const email = normalizeEmail(emailValue);
    const password = validatePassword(passwordValue);
    const enrollment = allowedRole === 'user' && prepared?.email === email && Date.now() < prepared.expiresAt ? prepared : undefined;
    if (enrollment && (!await hasher.verify(enrollment.passwordHash, password) || Date.now() >= enrollment.expiresAt)) return;
    const passwordHash = enrollment?.passwordHash ?? await hasher.hash(password);
    const client = await pool.connect();
    let connectionFailure: Error | undefined;

    try {
      await client.query('BEGIN');
      const userResult = await client.query<UserRecord>(
        `INSERT INTO axiora.users (uid, email, email_normalized)
         VALUES ($1, $2, $2)
         RETURNING uid, email, email_normalized, role`,
        [enrollment?.uid ?? randomUUID(), email]
      );
      const user = userResult.rows[0];
      if (!user || user.role !== 'user') {
        throw new Error('Registration role invariant failed');
      }
      await client.query(
        `INSERT INTO axiora.auth_credentials (user_uid, password_hash, password_changed_at)
         VALUES ($1, $2, clock_timestamp())`,
        [user.uid, passwordHash]
      );
      await client.query('COMMIT');
    } catch (error) {
      try {
        await client.query('ROLLBACK');
      } catch {
        // Discard a connection whose transaction state cannot be trusted.
        connectionFailure = new Error('Authentication transaction rollback failed');
      }
      if (isUniqueViolation(error) && !connectionFailure) {
        // Same public acknowledgement as a new account, without a session.
        return;
      }
      throw new AuthError(500, 'Registration unavailable');
    } finally {
      client.release(connectionFailure);
    }
  }

  async function login(emailValue: string, passwordValue: string) {
    let email: string;
    try { email = normalizeEmail(emailValue); } catch {
      throw new AuthError(401, 'Invalid credentials');
    }
    if (typeof passwordValue !== 'string' || passwordValue.length < 1 || passwordValue.length > 128) {
      throw new AuthError(401, 'Invalid credentials');
    }
    const client = await pool.connect();
    try {
      const result = await client.query<LoginRecord>(
        `SELECT u.uid, u.email, u.email_normalized, u.role, u.account_status,
                u.auth_version, c.password_hash
         FROM axiora.users u
         JOIN axiora.auth_credentials c ON c.user_uid = u.uid
         WHERE u.email_normalized = $1`,
        [email]
      );
      const record = result.rows[0];
      const fallback = await dummyHash;
      const eligible = record?.account_status === 'active' && record.role === allowedRole;
      let verified = false;
      try {
        verified = await hasher.verify(eligible ? record.password_hash : fallback, passwordValue);
      } catch {
        // Corrupt stored hashes must not create a fast account-specific failure.
        await hasher.verify(fallback, passwordValue);
        verified = false;
      }
      if (!verified || !eligible || !record) {
        throw new AuthError(401, 'Invalid credentials');
      }
      const session = newSession();
      await client.query(
        `INSERT INTO axiora.auth_sessions
         (id, user_uid, refresh_hash, family_id, expires_at, auth_version)
         VALUES ($1, $2, $3, $1, $4, $5)`,
        [session.id, record.uid, session.hash, session.expiresAt, record.auth_version]
      );
      return {
        user: publicUser({
          uid: record.uid,
          email: record.email ?? record.email_normalized,
          email_normalized: record.email_normalized,
          role: record.role
        }),
        token: session.token
      };
    } catch (error) {
      if (error instanceof AuthError) {
        throw error;
      }
      throw new AuthError(500, 'Authentication unavailable');
    } finally {
      client.release();
    }
  }

  async function logout(token: string): Promise<void> {
    if (!token) {
      return;
    }
    const client = await pool.connect();
    try {
      await client.query(
        `UPDATE axiora.auth_sessions
         SET revoked_at = clock_timestamp()
         WHERE refresh_hash = $1 AND revoked_at IS NULL`,
        [tokenHash(token)]
      );
    } catch {
      throw new AuthError(500, 'Authentication unavailable');
    } finally {
      client.release();
    }
  }

  async function me(token: string): Promise<UserRecord> {
    if (!token) {
      throw new AuthError(401, 'Authentication required');
    }
    const client = await pool.connect();
    try {
      const result = await client.query<SessionUserRecord>(
        `SELECT u.uid, u.email, u.email_normalized, u.role, u.account_status,
                s.auth_version AS session_auth_version,
                u.auth_version AS user_auth_version
         FROM axiora.auth_sessions s
         JOIN axiora.users u ON u.uid = s.user_uid
         WHERE s.refresh_hash = $1
           AND s.revoked_at IS NULL
           AND s.expires_at > clock_timestamp()`,
        [tokenHash(token)]
      );
      const record = result.rows[0];
      if (!record || record.account_status !== 'active' || record.role !== allowedRole
        || record.session_auth_version !== record.user_auth_version) {
        throw new AuthError(401, 'Authentication required');
      }
      return publicUser({
        uid: record.uid,
        email: record.email ?? '',
        email_normalized: record.email_normalized ?? '',
        role: record.role
      });
    } catch (error) {
      if (error instanceof AuthError) {
        throw error;
      }
      throw new AuthError(500, 'Authentication unavailable');
    } finally {
      client.release();
    }
  }

  return { register, login, logout, me };
}

export { normalizeEmail, tokenHash };
