import { Timestamp } from 'firebase/firestore';
import { describe, expect, it } from 'vitest';

import {
  mapInsuranceChangeRequest,
  normalizeInsuranceChangeStatus,
  toInsuranceDate,
} from './insurance-change-request.model';

describe('insurance change request mapper', () => {
  it('maps the canonical request and preserves the Firestore document ID', () => {
    const result = mapInsuranceChangeRequest('request-1', {
      id: 'request-1',
      userId: 'user-1',
      userEmail: 'user@example.test',
      userFullName: 'User One',
      oldInsuranceNumber: 'OLD-1',
      requestedInsuranceNumber: 'NEW-1',
      status: 'pending',
      reason: 'New contract',
      createdAt: Timestamp.fromMillis(1_700_000_000_000),
      reviewedAt: null,
      reviewedBy: null,
      adminComment: null,
    });
    expect(result).toMatchObject({
      id: 'request-1',
      userId: 'user-1',
      status: 'pending',
      malformed: false,
    });
    expect(result.createdAt?.getTime()).toBe(1_700_000_000_000);
  });

  it('maps only explicit canonical statuses and never treats missing as pending', () => {
    expect(normalizeInsuranceChangeStatus('pending')).toBe('pending');
    expect(normalizeInsuranceChangeStatus('approved')).toBe('approved');
    expect(normalizeInsuranceChangeStatus('rejected')).toBe('rejected');
    expect(normalizeInsuranceChangeStatus(undefined)).toBe('unknown');
    expect(normalizeInsuranceChangeStatus(null)).toBe('unknown');
    expect(normalizeInsuranceChangeStatus('')).toBe('unknown');
  });

  it('fails closed for identity, status, date, and unchanged-number corruption', () => {
    const base = {
      id: 'request-1',
      userId: 'user-1',
      oldInsuranceNumber: 'OLD-1',
      requestedInsuranceNumber: 'NEW-1',
      status: 'pending',
      createdAt: '2026-10-08T10:00:00.000Z',
      reviewedAt: null,
      reviewedBy: null,
      adminComment: null,
    };
    expect(mapInsuranceChangeRequest('request-1', { ...base, id: 'wrong' }).malformed).toBe(true);
    expect(mapInsuranceChangeRequest('request-1', { ...base, status: 'other' }).malformed).toBe(
      true,
    );
    expect(mapInsuranceChangeRequest('request-1', { ...base, createdAt: 'bad' }).malformed).toBe(
      true,
    );
    expect(
      mapInsuranceChangeRequest('request-1', {
        ...base,
        requestedInsuranceNumber: ' old-1 ',
      }).malformed,
    ).toBe(true);
  });

  it('maps Timestamp, ISO, and invalid dates safely', () => {
    expect(toInsuranceDate('2026-10-08T10:00:00.000Z')?.toISOString()).toBe(
      '2026-10-08T10:00:00.000Z',
    );
    expect(toInsuranceDate('bad')).toBeNull();
    expect(toInsuranceDate(null)).toBeNull();
  });
});
