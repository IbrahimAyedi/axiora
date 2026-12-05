import { TestBed } from '@angular/core/testing';
import { BehaviorSubject } from 'rxjs';
import { beforeEach, describe, expect, it } from 'vitest';

import { AdminAuthState, AuthService } from './auth.service';
import {
  AdminUserDirectoryService,
  USER_DIRECTORY_LIMIT,
  USER_DIRECTORY_SOURCE,
  UserDirectorySnapshotDoc,
} from './admin-user-directory.service';

interface Listener {
  next: (docs: readonly UserDirectorySnapshotDoc[]) => void;
  error: (code: string) => void;
  unsubscribed: number;
}
const listeners: Listener[] = [];
const source = {
  listen: (next: Listener['next'], error: Listener['error']) => {
    const listener = { next, error, unsubscribed: 0 };
    listeners.push(listener);
    return () => {
      listener.unsubscribed += 1;
    };
  },
};
const ADMIN: AdminAuthState = {
  status: 'authenticated',
  user: { uid: 'admin-1', email: 'admin@test', displayName: 'Admin', role: 'admin' },
  message: null,
};
const OUT: AdminAuthState = { status: 'unauthenticated', user: null, message: null };
const LOADING: AdminAuthState = { status: 'loading', user: null, message: null };
const docs = (ids: string[]): UserDirectorySnapshotDoc[] =>
  ids.map((id) => ({ id, data: () => ({ uid: id }) }));

describe('AdminUserDirectoryService', () => {
  let auth: BehaviorSubject<AdminAuthState>;
  let service: AdminUserDirectoryService;
  beforeEach(() => {
    listeners.length = 0;
    auth = new BehaviorSubject(ADMIN);
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: USER_DIRECTORY_SOURCE, useValue: source },
        {
          provide: AuthService,
          useValue: { state$: auth.asObservable(), currentState: () => auth.value },
        },
      ],
    });
    service = TestBed.inject(AdminUserDirectoryService);
  });

  it('exposes read lifecycle only and no HTTP/Flask surface', () => {
    const operations = Object.getOwnPropertyNames(AdminUserDirectoryService.prototype);
    expect(operations).toEqual(expect.arrayContaining(['watch', 'retry']));
    for (const forbidden of ['create', 'update', 'delete', 'disable', 'setRole'])
      expect(operations).not.toContain(forbidden);
    expect(operations.join(' ').toLowerCase()).not.toMatch(/http|flask|mysql/);
  });
  it('uses the bounded initial contract', () => expect(USER_DIRECTORY_LIMIT).toBe(50));
  it('opens only one listener for concurrent watchers', () => {
    service.watch().subscribe();
    service.watch().subscribe();
    expect(listeners).toHaveLength(1);
  });
  it('does not listen while signed out', () => {
    auth.next(OUT);
    service.watch().subscribe();
    expect(listeners).toHaveLength(0);
  });
  it('preserves backend UID ordering', () => {
    let ids: string[] = [];
    service.watch().subscribe((s) => (ids = s.data.map((u) => u.id)));
    listeners[0].next(docs(['a', 'b', 'c']));
    expect(ids).toEqual(['a', 'b', 'c']);
  });
  it('flags a full initial window', () => {
    let limited = false;
    service.watch().subscribe((s) => (limited = s.limited));
    listeners[0].next(docs(Array.from({ length: 50 }, (_, i) => String(i))));
    expect(limited).toBe(true);
  });
  it('clears stale data and listener on logout and ignores late events', () => {
    let latest: unknown[] = [];
    service.watch().subscribe((s) => (latest = [...s.data]));
    listeners[0].next(docs(['a']));
    auth.next(OUT);
    expect(latest).toEqual([]);
    expect(listeners[0].unsubscribed).toBe(1);
    listeners[0].next(docs(['stale']));
    expect(latest).toEqual([]);
  });
  it('clears across account switch and starts exactly one replacement', () => {
    let count = 0;
    service.watch().subscribe((s) => (count = s.data.length));
    listeners[0].next(docs(['a']));
    auth.next(LOADING);
    expect(count).toBe(0);
    auth.next({ ...ADMIN, user: { ...ADMIN.user!, uid: 'admin-2' } });
    expect(listeners).toHaveLength(2);
    expect(listeners[0].unsubscribed).toBe(1);
  });
  it('stops when the final watcher leaves', () => {
    const one = service.watch().subscribe();
    const two = service.watch().subscribe();
    one.unsubscribe();
    expect(listeners[0].unsubscribed).toBe(0);
    two.unsubscribe();
    expect(listeners[0].unsubscribed).toBe(1);
  });
  it('maps permission errors and stops', () => {
    let error: string | null = null;
    service.watch().subscribe((s) => (error = s.error));
    listeners[0].error('permission-denied');
    expect(error).toBe('permission-denied');
    expect(listeners[0].unsubscribed).toBe(1);
  });
  it('retry replaces the active listener', () => {
    service.watch().subscribe();
    service.retry();
    expect(listeners).toHaveLength(2);
    expect(listeners[0].unsubscribed).toBe(1);
  });
});
