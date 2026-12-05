import { describe, expect, it, vi } from 'vitest';

import { mapFirebaseAuthError, mapMfaError, resolveAdminIdentity } from './auth.service';

describe('Firebase admin authentication errors', () => {
  it.each(['auth/invalid-credential', 'auth/user-not-found', 'auth/wrong-password'])(
    'does not expose raw credential errors for %s',
    (code) => {
      const error = mapFirebaseAuthError({ code, message: 'raw backend detail' });

      expect(error.kind).toBe('invalid-credentials');
      expect(error.message).toBe('Email ou mot de passe incorrect.');
      expect(error.message).not.toContain('raw backend detail');
    },
  );

  it('maps network failures to a usable message', () => {
    const error = mapFirebaseAuthError({ code: 'auth/network-request-failed' });

    expect(error.kind).toBe('unavailable');
    expect(error.message).toContain('réseau');
  });
});

describe('administrator TOTP gate', () => {
  const identity = { uid: 'admin-1', email: 'admin@example.test', displayName: null };
  const profile = async () => ({ exists: true, data: { role: 'admin' } });

  it('requires enrollment for an exact-role admin without TOTP', async () => {
    const result = await resolveAdminIdentity(identity, profile, async () => ({
      hasTotpEnrollment: false,
      signInSecondFactor: null,
    }));
    expect(result.state.status).toBe('mfa-enrollment-required');
    expect(result.state.user).toBeNull();
    expect(result.shouldSignOut).toBe(false);
  });

  it('rejects a password-only session for an enrolled admin', async () => {
    const result = await resolveAdminIdentity(identity, profile, async () => ({
      hasTotpEnrollment: true,
      signInSecondFactor: null,
    }));
    expect(result.state.status).toBe('mfa-sign-in-required');
    expect(result.state.user).toBeNull();
    expect(result.shouldSignOut).toBe(true);
  });

  it('allows an enrolled admin only with TOTP sign-in evidence', async () => {
    const result = await resolveAdminIdentity(identity, profile, async () => ({
      hasTotpEnrollment: true,
      signInSecondFactor: 'totp',
    }));
    expect(result.state.status).toBe('authenticated');
    expect(result.state.user?.role).toBe('admin');
  });

  it('checks the authoritative role before reading MFA evidence', async () => {
    const loadMfa = vi.fn(async () => ({ hasTotpEnrollment: true, signInSecondFactor: 'totp' }));
    const result = await resolveAdminIdentity(
      identity,
      async () => ({ exists: true, data: { role: 'Admin' } }),
      loadMfa,
    );
    expect(result.state.status).toBe('unauthorized');
    expect(result.shouldSignOut).toBe(true);
    expect(loadMfa).not.toHaveBeenCalled();
  });

  it('fails closed when token or enrollment verification is unavailable', async () => {
    const result = await resolveAdminIdentity(identity, profile, async () => {
      throw new Error('token unavailable');
    });
    expect(result.state.status).toBe('verification-unavailable');
    expect(result.state.user).toBeNull();
  });

  it.each(['auth/invalid-verification-code', 'auth/code-expired'])(
    'does not reveal backend details for %s',
    (code) => {
      const error = mapMfaError({ code, message: 'backend secret' });
      expect(error.kind).toBe('invalid-mfa-code');
      expect(error.message).not.toContain('backend secret');
    },
  );
});

describe('admin role verification hardening', () => {
  it('fails closed without signing out when role verification is temporarily unavailable', async () => {
    const resolution = await resolveAdminIdentity(
      { uid: 'admin-1', email: 'admin@example.test', displayName: null },
      async () => {
        throw new Error('temporary Firestore outage');
      },
    );

    expect(resolution.state.status).toBe('verification-unavailable');
    expect(resolution.state.user).toBeNull();
    expect(resolution.shouldSignOut).toBe(false);
  });

  it('signs out an authenticated account whose authoritative profile is not admin', async () => {
    const resolution = await resolveAdminIdentity(
      { uid: 'user-1', email: 'user@example.test', displayName: null },
      async () => ({ exists: true, data: { role: 'user' } }),
    );

    expect(resolution.state.status).toBe('unauthorized');
    expect(resolution.state.user).toBeNull();
    expect(resolution.shouldSignOut).toBe(true);
  });

  it('accepts only the exact authoritative admin role', async () => {
    const resolution = await resolveAdminIdentity(
      { uid: 'admin-1', email: 'admin@example.test', displayName: null },
      async () => ({ exists: true, data: { role: 'admin', fullName: 'Admin One' } }),
    );

    expect(resolution.state.status).toBe('authenticated');
    expect(resolution.state.user?.role).toBe('admin');
    expect(resolution.shouldSignOut).toBe(false);
  });
});
