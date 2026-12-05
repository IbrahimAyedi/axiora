import { TestBed } from '@angular/core/testing';
import { BehaviorSubject } from 'rxjs';
import { beforeEach, describe, expect, it } from 'vitest';

import {
  ApprovedConstatQueueService,
  QUEUE_LIMIT,
  QUEUE_SOURCE,
  QueueListenRequest,
  QueueSnapshotDoc,
} from './approved-constat-queue.service';
import { AdminAuthState, AuthService } from './auth.service';

interface FakeListener {
  request: QueueListenRequest;
  next: (docs: readonly QueueSnapshotDoc[]) => void;
  error: (code: string) => void;
  unsubscribed: number;
}

const listeners: FakeListener[] = [];
const fakeSource = {
  listen: (
    request: QueueListenRequest,
    next: FakeListener['next'],
    error: FakeListener['error'],
  ) => {
    const listener: FakeListener = { request, next, error, unsubscribed: 0 };
    listeners.push(listener);
    return () => {
      listener.unsubscribed += 1;
    };
  },
};
const ADMIN: AdminAuthState = {
  status: 'authenticated',
  user: { uid: 'admin-1', email: 'admin@example.test', displayName: 'Admin', role: 'admin' },
  message: null,
};
const SIGNED_OUT: AdminAuthState = { status: 'unauthenticated', user: null, message: null };
const LOADING: AdminAuthState = { status: 'loading', user: null, message: null };

function snapshotOf(ids: string[]): QueueSnapshotDoc[] {
  return ids.map((id, index) => ({
      id,
      data: () => ({
        ownerUid: 'owner',
        approverUid: 'party-b',
        status: 'submitted',
        approvalStatus: 'accepted',
        mirroredAt: new Date(Date.UTC(2026, 9, 7, 10, index)).toISOString(),
      }),
    }));
}

describe('ApprovedConstatQueueService read-only contract', () => {
  it('exposes only read/subscription lifecycle operations', () => {
    const operations = Object.getOwnPropertyNames(ApprovedConstatQueueService.prototype);
    expect(operations).toContain('watch');
    expect(operations).toContain('retry');
    for (const forbidden of ['create', 'update', 'delete', 'approve', 'reject']) {
      expect(operations).not.toContain(forbidden);
    }
  });

  it('has no Flask/HTTP operation surface', () => {
    const operations = Object.getOwnPropertyNames(ApprovedConstatQueueService.prototype).join(' ');
    expect(operations).not.toContain('http');
    expect(operations).not.toContain('api');
    expect(operations).not.toContain('flask');
  });
});

describe('ApprovedConstatQueueService listener lifecycle', () => {
  let authState: BehaviorSubject<AdminAuthState>;
  let service: ApprovedConstatQueueService;

  beforeEach(() => {
    listeners.length = 0;
    authState = new BehaviorSubject<AdminAuthState>(ADMIN);
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: QUEUE_SOURCE, useValue: fakeSource },
        {
          provide: AuthService,
          useValue: { state$: authState.asObservable(), currentState: () => authState.value },
        },
      ],
    });
    service = TestBed.inject(ApprovedConstatQueueService);
  });

  it('orders newest first by mirroredAt with an initial limit', () => {
    service.watch().subscribe();
    expect(listeners[0].request.orderField).toBe('mirroredAt');
    expect(listeners[0].request.limit).toBe(QUEUE_LIMIT);
    expect(QUEUE_LIMIT).toBe(50);
  });

  it('does not open a listener before anyone watches', () => {
    expect(listeners).toHaveLength(0);
  });

  it('does not open a listener for a non-admin session', () => {
    authState.next(SIGNED_OUT);
    service.watch().subscribe();
    expect(listeners).toHaveLength(0);
  });

  it('shares one listener between concurrent watchers', () => {
    service.watch().subscribe();
    service.watch().subscribe();
    expect(listeners).toHaveLength(1);
  });

  it('destroys the listener and clears data on sign-out', () => {
    const seen: number[] = [];
    service.watch().subscribe((state) => seen.push(state.data.length));
    listeners[0].next(snapshotOf(['a', 'b']));
    expect(seen.at(-1)).toBe(2);

    authState.next(SIGNED_OUT);

    expect(listeners[0].unsubscribed).toBe(1);
    expect(seen.at(-1)).toBe(0);
  });

  it('leaves no stale admin data for a late subscriber after sign-out', () => {
    service.watch().subscribe();
    listeners[0].next(snapshotOf(['a']));
    authState.next(SIGNED_OUT);

    let latest: unknown;
    service.watch().subscribe((state) => (latest = state));
    expect((latest as { data: unknown[] }).data).toEqual([]);
    expect(listeners).toHaveLength(1);
  });

  it('ignores a late snapshot or error from a destroyed listener', () => {
    const seen: { data: readonly unknown[]; error: string | null }[] = [];
    service.watch().subscribe((state) => seen.push(state));
    listeners[0].next(snapshotOf(['a']));
    authState.next(SIGNED_OUT);

    listeners[0].next(snapshotOf(['stale-1', 'stale-2']));
    listeners[0].error('permission-denied');

    expect(seen.at(-1)).toMatchObject({ data: [], error: null });
  });

  it('login → logout → login yields exactly one live listener and no duplicates', () => {
    service.watch().subscribe();
    expect(listeners).toHaveLength(1);

    authState.next(SIGNED_OUT);
    expect(listeners[0].unsubscribed).toBe(1);

    authState.next(LOADING);
    authState.next(ADMIN);
    expect(listeners).toHaveLength(2);
    expect(listeners[0].unsubscribed).toBe(1);
    expect(listeners[1].unsubscribed).toBe(0);

    authState.next(ADMIN);
    expect(listeners).toHaveLength(2);
  });

  it('does not leak the previous admin data across an account switch', () => {
    const seen: number[] = [];
    service.watch().subscribe((state) => seen.push(state.data.length));
    listeners[0].next(snapshotOf(['a', 'b', 'c']));

    authState.next(LOADING); // sign-in of another account passes through loading
    expect(seen.at(-1)).toBe(0);
    authState.next({ ...ADMIN, user: { ...ADMIN.user!, uid: 'admin-2' } });

    expect(listeners).toHaveLength(2);
    expect(seen.at(-1)).toBe(0);
  });

  it('tears down when the last watcher unsubscribes', () => {
    const first = service.watch().subscribe();
    const second = service.watch().subscribe();
    first.unsubscribe();
    expect(listeners[0].unsubscribed).toBe(0);
    second.unsubscribe();
    expect(listeners[0].unsubscribed).toBe(1);
  });

  it('retry replaces the listener without leaving the old one active', () => {
    service.watch().subscribe();
    service.retry();
    expect(listeners).toHaveLength(2);
    expect(listeners[0].unsubscribed).toBe(1);
  });

  it('maps permission errors and stops that listener', () => {
    let latest: { error: string | null } | undefined;
    service.watch().subscribe((state) => (latest = state));
    listeners[0].error('permission-denied');
    expect(latest?.error).toBe('permission-denied');
    expect(listeners[0].unsubscribed).toBe(1);
  });

  it('flags the limit only when the initial limit is reached', () => {
    let latest: { limited: boolean } | undefined;
    service.watch().subscribe((state) => (latest = state));
    listeners[0].next(snapshotOf(['a']));
    expect(latest?.limited).toBe(false);
    listeners[0].next(snapshotOf(Array.from({ length: QUEUE_LIMIT }, (_, i) => `id-${i}`)));
    expect(latest?.limited).toBe(true);
  });

  it('presents mirrors newest first', () => {
    let ids: string[] = [];
    service.watch().subscribe((state) => (ids = state.data.map((item) => item.id)));
    listeners[0].next(snapshotOf(['old', 'mid', 'new']));
    expect(ids).toEqual(['new', 'mid', 'old']);
  });
});
