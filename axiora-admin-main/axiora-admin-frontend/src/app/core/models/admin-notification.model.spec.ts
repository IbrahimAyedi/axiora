import { describe, expect, it } from 'vitest';

import { mapAdminNotification, notificationRoute } from './admin-notification.model';

describe('admin notification mapper', () => {
  it('maps the canonical allowlist and derives the deterministic insurance request ID', () => {
    const item = mapAdminNotification('notif_insurance_approved_request-1', {
      id: 'notif_insurance_approved_request-1',
      userId: 'admin-1',
      type: 'insurance_change_approved',
      title: 'Approved',
      body: 'Safe plain text',
      read: false,
      createdAt: '2026-10-08T12:00:00.000Z',
      secret: 'PRIVATE',
      url: 'javascript:alert(1)',
    });
    expect(item).toMatchObject({
      recipientUid: 'admin-1',
      insuranceRequestId: 'request-1',
      read: false,
      malformed: false,
    });
    expect(item).not.toHaveProperty('secret');
    expect(item).not.toHaveProperty('url');
  });

  it('renders unknown types safely without navigation', () => {
    const item = mapAdminNotification('unknown-1', {
      id: 'unknown-1',
      userId: 'admin-1',
      type: 'external_link',
      title: '<b>Text</b>',
      body: '<script>no</script>',
      read: false,
      createdAt: '2026-10-08',
    });
    expect(item.type).toBe('unknown');
    expect(notificationRoute(item)).toBeNull();
    expect(item.title).toBe('<b>Text</b>');
  });

  it('fails closed on malformed timestamps and missing fields', () => {
    const item = mapAdminNotification('broken', {
      id: 'wrong',
      createdAt: 'not-a-date',
      read: 'false',
    });
    expect(item.createdAt).toBeNull();
    expect(item.read).toBe(false);
    expect(item.malformed).toBe(true);
  });

  it('normalizes Firestore-like timestamps', () => {
    expect(
      mapAdminNotification('n', {
        id: 'n',
        userId: 'u',
        type: 'constat_request',
        title: 't',
        body: 'b',
        read: true,
        createdAt: { toDate: () => new Date(0) },
      }).createdAt?.getTime(),
    ).toBe(0);
  });

  it('maps only verified internal routes and rejects unsafe identifiers', () => {
    const constat = mapAdminNotification('notif_admin_approved_case-1', {
      id: 'notif_admin_approved_case-1',
      userId: 'u',
      type: 'admin_approval',
      title: 't',
      body: 'b',
      read: false,
      createdAt: '2026-10-08',
      constatId: 'case-1',
    });
    expect(notificationRoute(constat)).toEqual(['/app/constats', 'case-1']);
    expect(notificationRoute({ ...constat, constatId: 'javascript:alert(1)' })).toBeNull();
    const insurance = mapAdminNotification('notif_insurance_rejected_req_2', {
      id: 'notif_insurance_rejected_req_2',
      userId: 'u',
      type: 'insurance_change_rejected',
      title: 't',
      body: 'b',
      read: false,
      createdAt: '2026-10-08',
    });
    expect(notificationRoute(insurance)).toEqual(['/app/insurance', 'req_2']);
  });
});
