import { describe, expect, it } from 'vitest';

import { mapAdminNotification } from './admin-notification.model';
import { buildAdminDashboard, DashboardInputs } from './admin-dashboard.model';
import { mapAdminUser } from './admin-user.model';
import { mapApprovedConstat } from './approved-constat.model';
import { mapInsuranceChangeRequest } from './insurance-change-request.model';

function inputs(): DashboardInputs {
  return {
    constats: {
      loading: false,
      error: null,
      limited: false,
      data: [
        mapApprovedConstat('c-pending', {
          id: 'c-pending',
          userId: 'owner',
          ownerUid: 'owner',
          approverUid: 'party',
          referenceNumber: 'AX-1',
          status: 'submitted',
          approvalStatus: 'accepted',
          adminReviewStatus: null,
          mirroredAt: '2026-10-08T10:00:00.000Z',
        }),
        mapApprovedConstat('c-approved', {
          id: 'c-approved',
          userId: 'owner',
          ownerUid: 'owner',
          approverUid: 'party',
          referenceNumber: 'AX-2',
          status: 'submitted',
          approvalStatus: 'accepted',
          adminReviewStatus: 'approved',
          adminReviewedAt: '2026-10-08T14:00:00.000Z',
          mirroredAt: '2026-10-08T09:00:00.000Z',
        }),
      ],
    },
    insurance: {
      loading: false,
      error: null,
      limited: false,
      data: [
        mapInsuranceChangeRequest('i-pending', {
          id: 'i-pending',
          userId: 'u',
          oldInsuranceNumber: 'OLD-1',
          requestedInsuranceNumber: 'NEW-1',
          status: 'pending',
          createdAt: '2026-10-08T11:00:00.000Z',
        }),
        mapInsuranceChangeRequest('i-rejected', {
          id: 'i-rejected',
          userId: 'u',
          oldInsuranceNumber: 'OLD-2',
          requestedInsuranceNumber: 'NEW-2',
          status: 'rejected',
          createdAt: '2026-10-08T08:00:00.000Z',
          reviewedAt: '2026-10-08T13:00:00.000Z',
          reviewedBy: 'admin',
          adminComment: 'private comment',
        }),
      ],
    },
    users: {
      loading: false,
      error: null,
      limited: false,
      data: [
        mapAdminUser('admin', {
          uid: 'admin',
          role: 'admin',
          email: 'private-admin@example.test',
          phone: 'PRIVATE-PHONE',
        }),
        mapAdminUser('user', { uid: 'user', role: 'user', insuranceNumber: 'PRIVATE-POLICY' }),
      ],
    },
    notifications: {
      loading: false,
      error: null,
      limited: false,
      unreadCount: 1,
      data: [
        mapAdminNotification('n-1', {
          id: 'n-1',
          userId: 'admin',
          type: 'constat_request',
          title: 'PRIVATE TITLE',
          body: 'PRIVATE BODY',
          read: false,
          createdAt: '2026-10-08T15:00:00.000Z',
        }),
      ],
    },
  };
}

describe('buildAdminDashboard', () => {
  it('aggregates pending metrics and exact status distributions', () => {
    const view = buildAdminDashboard(inputs());
    expect(view.pendingConstats).toEqual({ value: 1, scope: 'exact' });
    expect(view.pendingInsurance).toEqual({ value: 1, scope: 'exact' });
    expect(view.users).toEqual({ value: 2, scope: 'exact' });
    expect(view.unreadNotifications).toEqual({ value: 1, scope: 'exact' });
    expect(view.constatDistribution.items.map((item) => item.value)).toEqual([1, 1, 0, 0]);
    expect(view.insuranceDistribution.items.map((item) => item.value)).toEqual([1, 0, 1, 0]);
    expect(view.userDistribution.items.map((item) => item.value)).toEqual([1, 1, 0, 0]);
  });

  it('labels every full source window as bounded', () => {
    const data = inputs();
    const view = buildAdminDashboard({
      constats: { ...data.constats, limited: true },
      insurance: { ...data.insurance, limited: true },
      users: { ...data.users, limited: true },
      notifications: { ...data.notifications, limited: true },
    });
    expect([
      view.pendingConstats.scope,
      view.pendingInsurance.scope,
      view.users.scope,
      view.unreadNotifications.scope,
    ]).toEqual(['bounded', 'bounded', 'bounded', 'bounded']);
    expect(view.constatDistribution.scope).toBe('bounded');
  });

  it('orders recent canonical activity newest first without PII or notification bodies', () => {
    const view = buildAdminDashboard(inputs());
    expect(view.recentActivity.map((item) => item.key)).toEqual([
      'notification-n-1',
      'constat-c-approved',
      'insurance-i-rejected',
      'insurance-i-pending',
      'constat-c-pending',
    ]);
    const serialized = JSON.stringify(view);
    for (const sensitive of [
      'PRIVATE BODY',
      'PRIVATE TITLE',
      'PRIVATE-PHONE',
      'PRIVATE-POLICY',
      'private-admin@example.test',
      'private comment',
    ])
      expect(serialized).not.toContain(sensitive);
  });

  it('keeps healthy widgets available on one-source failure', () => {
    const data = inputs();
    const view = buildAdminDashboard({
      ...data,
      insurance: { loading: false, data: [], error: 'permission-denied', limited: false },
    });
    expect(view.partialFailure).toBe(true);
    expect(view.pendingInsurance).toEqual({ value: null, scope: 'unavailable' });
    expect(view.pendingConstats.value).toBe(1);
    expect(view.users.value).toBe(2);
  });

  it('represents an all-empty successful dashboard cleanly', () => {
    const data = inputs();
    const view = buildAdminDashboard({
      constats: { ...data.constats, data: [] },
      insurance: { ...data.insurance, data: [] },
      users: { ...data.users, data: [] },
      notifications: { ...data.notifications, data: [], unreadCount: 0 },
    });
    expect(view.allEmpty).toBe(true);
    expect(view.recentActivity).toEqual([]);
    expect(view.loading).toBe(false);
  });
});
