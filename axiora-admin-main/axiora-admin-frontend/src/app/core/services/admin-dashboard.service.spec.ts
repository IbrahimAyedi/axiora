import { TestBed } from '@angular/core/testing';
import { BehaviorSubject, Observable } from 'rxjs';
import { beforeEach, describe, expect, it } from 'vitest';

import { AdminNotificationState, AdminNotificationService } from './admin-notification.service';
import { AdminUserDirectoryService, UserDirectoryState } from './admin-user-directory.service';
import { AdminDashboardService } from './admin-dashboard.service';
import { ApprovedConstatQueueService, QueueState } from './approved-constat-queue.service';
import { InsuranceChangeQueueService, InsuranceQueueState } from './insurance-change-queue.service';

const queue = new BehaviorSubject<QueueState>({
  loading: false,
  data: [],
  error: null,
  limited: false,
});
const insurance = new BehaviorSubject<InsuranceQueueState>({
  loading: false,
  data: [],
  error: null,
  limited: false,
});
const users = new BehaviorSubject<UserDirectoryState>({
  loading: false,
  data: [],
  error: null,
  limited: false,
});
const notifications = new BehaviorSubject<AdminNotificationState>({
  loading: false,
  data: [],
  unreadCount: 0,
  error: null,
  limited: false,
});
const retries = { queue: 0, insurance: 0, users: 0, notifications: 0 };
function tracked<T>(subject: BehaviorSubject<T>, active: { value: number }): Observable<T> {
  return new Observable((subscriber) => {
    active.value += 1;
    const subscription = subject.subscribe(subscriber);
    return () => {
      active.value -= 1;
      subscription.unsubscribe();
    };
  });
}

describe('AdminDashboardService', () => {
  let service: AdminDashboardService;
  let active: {
    queue: { value: number };
    insurance: { value: number };
    users: { value: number };
    notifications: { value: number };
  };
  beforeEach(() => {
    queue.next({ loading: false, data: [], error: null, limited: false });
    insurance.next({ loading: false, data: [], error: null, limited: false });
    users.next({ loading: false, data: [], error: null, limited: false });
    notifications.next({ loading: false, data: [], unreadCount: 0, error: null, limited: false });
    active = {
      queue: { value: 0 },
      insurance: { value: 0 },
      users: { value: 0 },
      notifications: { value: 0 },
    };
    Object.keys(retries).forEach((key) => (retries[key as keyof typeof retries] = 0));
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        {
          provide: ApprovedConstatQueueService,
          useValue: { watch: () => tracked(queue, active.queue), retry: () => retries.queue++ },
        },
        {
          provide: InsuranceChangeQueueService,
          useValue: {
            watch: () => tracked(insurance, active.insurance),
            retry: () => retries.insurance++,
          },
        },
        {
          provide: AdminUserDirectoryService,
          useValue: { watch: () => tracked(users, active.users), retry: () => retries.users++ },
        },
        {
          provide: AdminNotificationService,
          useValue: {
            watch: () => tracked(notifications, active.notifications),
            retry: () => retries.notifications++,
          },
        },
      ],
    });
    service = TestBed.inject(AdminDashboardService);
  });

  it('shares one subscription to each existing source between dashboard watchers', () => {
    const one = service.watch().subscribe();
    const two = service.watch().subscribe();
    expect(Object.values(active).map((item) => item.value)).toEqual([1, 1, 1, 1]);
    one.unsubscribe();
    expect(active.queue.value).toBe(1);
    two.unsubscribe();
    expect(Object.values(active).map((item) => item.value)).toEqual([0, 0, 0, 0]);
  });
  it('clears aggregate values when sources clear for logout or account switch', () => {
    const seen: number[] = [];
    service.watch().subscribe((view) => seen.push(view.pendingConstats.value ?? -1));
    queue.next({ loading: true, data: [], error: null, limited: false });
    insurance.next({ loading: true, data: [], error: null, limited: false });
    users.next({ loading: true, data: [], error: null, limited: false });
    notifications.next({ loading: true, data: [], unreadCount: 0, error: null, limited: false });
    expect(seen.at(-1)).toBe(-1);
  });
  it('retries all read sources and exposes no write methods', () => {
    service.retry();
    expect(retries).toEqual({ queue: 1, insurance: 1, users: 1, notifications: 1 });
    const operations = Object.getOwnPropertyNames(AdminDashboardService.prototype);
    expect(operations).toEqual(expect.arrayContaining(['watch', 'retry']));
    for (const forbidden of ['create', 'update', 'delete', 'approve', 'reject', 'markRead'])
      expect(operations).not.toContain(forbidden);
    expect(operations.join(' ').toLowerCase()).not.toMatch(/flask|mysql|http/);
  });
});
