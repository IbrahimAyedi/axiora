import { TestBed } from '@angular/core/testing';
import { BehaviorSubject } from 'rxjs';
import { beforeEach, describe, expect, it } from 'vitest';

import { AdminAuthState, AuthService } from './auth.service';
import {
  INSURANCE_QUEUE_LIMIT,
  INSURANCE_QUEUE_SOURCE,
  InsuranceChangeQueueService,
  InsuranceQueueSnapshotDoc,
} from './insurance-change-queue.service';

interface FakeListener {
  next: (docs: readonly InsuranceQueueSnapshotDoc[]) => void;
  error: (code: string) => void;
  unsubscribed: number;
}

const listeners: FakeListener[] = [];
const source = {
  listen: (next: FakeListener['next'], error: FakeListener['error']) => {
    const listener = { next, error, unsubscribed: 0 };
    listeners.push(listener);
    return () => (listener.unsubscribed += 1);
  },
};
const ADMIN: AdminAuthState = {
  status: 'authenticated',
  user: { uid: 'admin-1', email: 'admin@example.test', displayName: 'Admin', role: 'admin' },
  message: null,
};
const SIGNED_OUT: AdminAuthState = { status: 'unauthenticated', user: null, message: null };

function documents(ids: string[]): InsuranceQueueSnapshotDoc[] {
  return ids.map((id, index) => ({
    id,
    data: () => ({
      id,
      userId: `user-${id}`,
      oldInsuranceNumber: `OLD-${id}`,
      requestedInsuranceNumber: `NEW-${id}`,
      status: 'pending',
      createdAt: `2026-10-08T10:${String(index).padStart(2, '0')}:00.000Z`,
      reviewedAt: null,
      reviewedBy: null,
      adminComment: null,
    }),
  }));
}

describe('InsuranceChangeQueueService', () => {
  let authState: BehaviorSubject<AdminAuthState>;
  let service: InsuranceChangeQueueService;

  beforeEach(() => {
    listeners.length = 0;
    authState = new BehaviorSubject(ADMIN);
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: INSURANCE_QUEUE_SOURCE, useValue: source },
        {
          provide: AuthService,
          useValue: { state$: authState.asObservable(), currentState: () => authState.value },
        },
      ],
    });
    service = TestBed.inject(InsuranceChangeQueueService);
  });

  it('opens one shared listener and sorts newest first', () => {
    let ids: string[] = [];
    service.watch().subscribe((state) => (ids = state.data.map((item) => item.id)));
    service.watch().subscribe();
    expect(listeners).toHaveLength(1);
    listeners[0].next(documents(['old', 'new']));
    expect(ids).toEqual(['new', 'old']);
  });

  it('cleans up on final unsubscribe', () => {
    const subscription = service.watch().subscribe();
    subscription.unsubscribe();
    expect(listeners[0].unsubscribed).toBe(1);
  });

  it('clears stale data and destroys the listener on logout', () => {
    let size = 0;
    service.watch().subscribe((state) => (size = state.data.length));
    listeners[0].next(documents(['one']));
    expect(size).toBe(1);
    authState.next(SIGNED_OUT);
    expect(size).toBe(0);
    expect(listeners[0].unsubscribed).toBe(1);
  });

  it('ignores callbacks from a destroyed listener and starts one listener after relogin', () => {
    let size = 0;
    service.watch().subscribe((state) => (size = state.data.length));
    authState.next(SIGNED_OUT);
    listeners[0].next(documents(['stale']));
    expect(size).toBe(0);
    authState.next(ADMIN);
    expect(listeners).toHaveLength(2);
  });

  it('maps permission errors and retries without duplicate listeners', () => {
    let error: string | null = null;
    service.watch().subscribe((state) => (error = state.error));
    listeners[0].error('permission-denied');
    expect(error).toBe('permission-denied');
    expect(listeners[0].unsubscribed).toBe(1);
    service.retry();
    expect(listeners).toHaveLength(2);
  });

  it('reports the bounded initial result limit', () => {
    let limited = false;
    service.watch().subscribe((state) => (limited = state.limited));
    listeners[0].next(documents(Array.from({ length: INSURANCE_QUEUE_LIMIT }, (_, i) => `${i}`)));
    expect(limited).toBe(true);
  });

  it('exposes no client mutation operation', () => {
    const operations = Object.getOwnPropertyNames(InsuranceChangeQueueService.prototype);
    for (const forbidden of ['create', 'update', 'delete', 'approve', 'reject']) {
      expect(operations).not.toContain(forbidden);
    }
  });
});
