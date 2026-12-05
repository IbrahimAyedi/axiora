import { Timestamp } from 'firebase/firestore';
import { beforeEach, describe, expect, it } from 'vitest';

import {
  mapApprovedConstat,
  normalizeAdminReviewStatus,
  toSafeDate,
} from './approved-constat.model';

describe('approved constat mapper', () => {
  it('preserves the Firestore document ID and canonical statuses', () => {
    const result = mapApprovedConstat('firestore-id', {
      id: 'untrusted-field-id',
      ownerUid: 'owner-1',
      approverUid: 'party-b-1',
      status: 'submitted',
      approvalStatus: 'accepted',
      adminReviewStatus: 'approved',
      adminReviewComment: 'Vérifié',
      adminReviewedAt: '2026-10-08T10:00:00.000Z',
      adminReviewedByUid: 'admin-1',
    });

    expect(result.id).toBe('firestore-id');
    expect(result.approvalStatus).toBe('accepted');
    expect(result.adminReviewStatus).toBe('approved');
    expect(result.adminReviewComment).toBe('Vérifié');
    expect(result.adminReviewedAt?.toISOString()).toBe('2026-10-08T10:00:00.000Z');
    expect(result.adminReviewedByUid).toBe('admin-1');
    expect(result.malformed).toBe(false);
  });

  it('maps missing and malformed optional fields without throwing', () => {
    const result = mapApprovedConstat('legacy-id', {
      ownerUid: 'owner-1',
      approverUid: 'party-b-1',
      status: 'submitted',
      approvalStatus: 'accepted',
      accidentDateTime: 'not-a-date',
      photoScanIds: 'not-an-array',
      driverSnapshot: 42,
    });

    expect(result.referenceNumber).toBeNull();
    expect(result.accidentDateTime).toBeNull();
    expect(result.partyAName).toBeNull();
    expect(result.photoCount).toBe(0);
  });

  it('normalizes Timestamp and ISO date values', () => {
    expect(toSafeDate(Timestamp.fromMillis(1_700_000_000_000))?.getTime()).toBe(1_700_000_000_000);
    expect(toSafeDate('2026-10-07T12:00:00.000Z')?.toISOString()).toBe('2026-10-07T12:00:00.000Z');
  });

  it('falls back safely for unknown workflow statuses', () => {
    const result = mapApprovedConstat('bad-status', {
      ownerUid: 'owner-1',
      approverUid: 'party-b-1',
      status: 'submitted',
      approvalStatus: 'invented',
      adminReviewStatus: 'invented',
    });
    expect(result.approvalStatus).toBe('unknown');
    expect(result.adminReviewStatus).toBe('unknown');
    expect(result.malformed).toBe(true);
  });
});

describe('adminReviewStatus normalization', () => {
  const base = {
    ownerUid: 'owner-1',
    approverUid: 'party-b-1',
    status: 'submitted',
    approvalStatus: 'accepted',
  };

  it('treats a missing adminReviewStatus as pending', () => {
    expect(mapApprovedConstat('a', base).adminReviewStatus).toBe('pending');
  });

  it('treats null (canonical trigger output) as pending', () => {
    expect(mapApprovedConstat('a', { ...base, adminReviewStatus: null }).adminReviewStatus).toBe(
      'pending',
    );
  });

  it("treats '' and whitespace (Firestore rules semantics) as pending", () => {
    expect(mapApprovedConstat('a', { ...base, adminReviewStatus: '' }).adminReviewStatus).toBe(
      'pending',
    );
    expect(mapApprovedConstat('a', { ...base, adminReviewStatus: '  ' }).adminReviewStatus).toBe(
      'pending',
    );
  });

  it.each(['approved', 'rejected'] as const)('keeps explicit canonical status %s', (status) => {
    expect(mapApprovedConstat('a', { ...base, adminReviewStatus: status }).adminReviewStatus).toBe(
      status,
    );
  });

  it('maps invented or non-string values to unknown, never to a decision', () => {
    expect(normalizeAdminReviewStatus('Approved')).toBe('unknown');
    expect(normalizeAdminReviewStatus('invented')).toBe('unknown');
    expect(normalizeAdminReviewStatus(42)).toBe('unknown');
  });

  it('all not-yet-reviewed representations normalize identically', () => {
    const values = [undefined, null, '', ' '];
    expect(new Set(values.map((value) => normalizeAdminReviewStatus(value)))).toEqual(
      new Set(['pending']),
    );
  });
});
