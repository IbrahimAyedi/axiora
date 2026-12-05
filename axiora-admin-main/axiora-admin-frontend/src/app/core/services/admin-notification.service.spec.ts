import { TestBed } from '@angular/core/testing';
import { BehaviorSubject } from 'rxjs';
import { beforeEach, describe, expect, it } from 'vitest';

import { AdminAuthState, AuthService } from './auth.service';
import {
  ADMIN_NOTIFICATION_LIMIT,
  ADMIN_NOTIFICATION_SOURCE,
  AdminNotificationService,
  NotificationSnapshotDoc,
} from './admin-notification.service';

interface Listener {
  uid: string;
  next: (docs: readonly NotificationSnapshotDoc[]) => void;
  error: (code: string) => void;
  unsubscribed: number;
}
const listeners: Listener[] = [];
const writes: { uid: string; id: string }[] = [];
const source = {
  listen: (uid: string, next: Listener['next'], error: Listener['error']) => {
    const listener = { uid, next, error, unsubscribed: 0 };
    listeners.push(listener);
    return () => {
      listener.unsubscribed += 1;
    };
  },
  markRead: async (uid: string, id: string) => {
    writes.push({ uid, id });
  },
};
const admin = (uid = 'admin-1'): AdminAuthState => ({
  status: 'authenticated',
  user: { uid, email: `${uid}@test`, displayName: uid, role: 'admin' },
  message: null,
});
const OUT: AdminAuthState = { status: 'unauthenticated', user: null, message: null };
function docs(ids: string[], recipient = 'admin-1'): NotificationSnapshotDoc[] {
  return ids.map((id, index) => ({
    id,
    data: () => ({
      id,
      userId: recipient,
      type: 'admin_approval',
      title: id,
      body: 'body',
      read: index > 0,
      createdAt: `2026-10-08T12:0${index}:00.000Z`,
      constatId: id,
    }),
  }));
}

describe('AdminNotificationService', () => {
  let auth: BehaviorSubject<AdminAuthState>;
  let service: AdminNotificationService;
  beforeEach(() => {
    listeners.length = 0;
    writes.length = 0;
    auth = new BehaviorSubject(admin());
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: ADMIN_NOTIFICATION_SOURCE, useValue: source },
        {
          provide: AuthService,
          useValue: { state$: auth.asObservable(), currentState: () => auth.value },
        },
      ],
    });
    service = TestBed.inject(AdminNotificationService);
  });

  it('exposes no notification creation or arbitrary mutation method', () => {
    const operations = Object.getOwnPropertyNames(AdminNotificationService.prototype);
    expect(operations).toEqual(expect.arrayContaining(['watch', 'retry', 'markRead']));
    for (const forbidden of ['create', 'send', 'broadcast', 'delete', 'update'])
      expect(operations).not.toContain(forbidden);
    expect(operations.join(' ').toLowerCase()).not.toMatch(/flask|mysql|http/);
  });
  it('uses a bounded own-recipient listener and shares it', () => {
    service.watch().subscribe();
    service.watch().subscribe();
    expect(ADMIN_NOTIFICATION_LIMIT).toBe(50);
    expect(listeners).toHaveLength(1);
    expect(listeners[0].uid).toBe('admin-1');
  });
  it('preserves backend newest-first order and counts unread in the loaded window', () => {
    let latest: { ids: string[]; unread: number } | undefined;
    service
      .watch()
      .subscribe((s) => (latest = { ids: s.data.map((n) => n.id), unread: s.unreadCount }));
    listeners[0].next(docs(['new', 'old']));
    expect(latest).toEqual({ ids: ['new', 'old'], unread: 1 });
  });
  it('flags the bounded window at the limit', () => {
    let limited = false;
    service.watch().subscribe((s) => (limited = s.limited));
    listeners[0].next(docs(Array.from({ length: 50 }, (_, i) => `n-${i}`)));
    expect(limited).toBe(true);
  });
  it('clears data, stops, and ignores late callbacks on logout', () => {
    let count = 0;
    service.watch().subscribe((s) => (count = s.data.length));
    listeners[0].next(docs(['n']));
    auth.next(OUT);
    expect(count).toBe(0);
    expect(listeners[0].unsubscribed).toBe(1);
    listeners[0].next(docs(['stale']));
    expect(count).toBe(0);
  });
  it('switches accounts without leaking or duplicating listeners', () => {
    let count = 0;
    service.watch().subscribe((s) => (count = s.data.length));
    listeners[0].next(docs(['private']));
    auth.next(admin('admin-2'));
    expect(count).toBe(0);
    expect(listeners[0].unsubscribed).toBe(1);
    expect(listeners[1].uid).toBe('admin-2');
  });
  it('stops after the final watcher and maps permission errors', () => {
    let error: string | null = null;
    const one = service.watch().subscribe();
    const two = service.watch().subscribe((s) => (error = s.error));
    one.unsubscribe();
    expect(listeners[0].unsubscribed).toBe(0);
    listeners[0].error('permission-denied');
    expect(error).toBe('permission-denied');
    expect(listeners[0].unsubscribed).toBe(1);
    two.unsubscribe();
  });
  it('marks only a loaded valid own unread notification', async () => {
    service.watch().subscribe();
    listeners[0].next(docs(['own']));
    await service.markRead('own');
    expect(writes).toEqual([{ uid: 'admin-1', id: 'own' }]);
    await expect(service.markRead('../other')).rejects.toThrow('notification-unavailable');
  });
  it('blocks mismatched, malformed, read, and cross-account updates', async () => {
    service.watch().subscribe();
    listeners[0].next(docs(['other'], 'admin-2'));
    await expect(service.markRead('other')).rejects.toThrow();
    expect(writes).toEqual([]);
    auth.next(admin('admin-2'));
    await expect(service.markRead('other')).rejects.toThrow();
    expect(writes).toEqual([]);
  });
  it('does not listen while unauthenticated and retry replaces one listener', () => {
    auth.next(OUT);
    service.watch().subscribe();
    expect(listeners).toHaveLength(0);
    auth.next(admin());
    expect(listeners).toHaveLength(1);
    service.retry();
    expect(listeners).toHaveLength(2);
    expect(listeners[0].unsubscribed).toBe(1);
  });
});
