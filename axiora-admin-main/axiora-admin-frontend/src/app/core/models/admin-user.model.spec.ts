import { describe, expect, it } from 'vitest';

import { mapAdminUser } from './admin-user.model';

describe('mapAdminUser', () => {
  it('maps only the allowlisted directory fields', () => {
    const user = mapAdminUser('uid-1', {
      uid: 'uid-1',
      firstName: ' Amina ',
      lastName: 'Ben Ali',
      fullName: 'ignored',
      email: 'amina@example.test',
      phone: ' 123 ',
      insuranceNumber: 'INS-1',
      role: 'admin',
      createdAt: '2026-10-08T10:00:00.000Z',
      token: 'PRIVATE',
      nestedSecret: { value: 1 },
    });
    expect(user).toMatchObject({
      id: 'uid-1',
      displayName: 'Amina Ben Ali',
      role: 'admin',
      malformed: false,
    });
    expect(user.createdAt?.toISOString()).toBe('2026-10-08T10:00:00.000Z');
    expect(user).not.toHaveProperty('token');
    expect(user).not.toHaveProperty('nestedSecret');
  });

  it('handles a sparse canonical record without trusting optional fields', () => {
    expect(mapAdminUser('uid-2', { uid: 'uid-2' })).toMatchObject({
      displayName: 'Utilisateur sans nom',
      role: 'unassigned',
      createdAt: null,
      malformed: false,
    });
  });

  it('treats unknown and non-string roles as unknown, never admin', () => {
    expect(mapAdminUser('uid-3', { uid: 'uid-3', role: 'super-admin' }).role).toBe('unknown');
    expect(mapAdminUser('uid-3', { uid: 'uid-3', role: 1 }).role).toBe('unknown');
  });

  it('normalizes Firestore-like timestamps and rejects invalid ones', () => {
    expect(
      mapAdminUser('uid-4', {
        uid: 'uid-4',
        createdAt: { toDate: () => new Date(0) },
      }).createdAt?.getTime(),
    ).toBe(0);
    expect(mapAdminUser('uid-4', { uid: 'uid-4', createdAt: 'not-a-date' }).createdAt).toBeNull();
  });

  it('flags missing or mismatched embedded UIDs as malformed', () => {
    expect(mapAdminUser('uid-5', {}).malformed).toBe(true);
    expect(mapAdminUser('uid-5', { uid: 'uid-other' }).malformed).toBe(true);
  });
});
