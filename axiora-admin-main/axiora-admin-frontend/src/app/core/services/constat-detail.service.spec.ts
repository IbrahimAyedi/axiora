import { TestBed } from '@angular/core/testing';
import { BehaviorSubject } from 'rxjs';
import { beforeEach, describe, expect, it, vi } from 'vitest';

import { AdminAuthState, AuthService } from './auth.service';
import {
  CONSTAT_DETAIL_SOURCE,
  ConstatDetailService,
  DetailSource,
  DetailState,
} from './constat-detail.service';

const ADMIN: AdminAuthState = {
  status: 'authenticated',
  user: { uid: 'admin', email: 'admin@example.test', displayName: 'Admin', role: 'admin' },
  message: null,
};

describe('ConstatDetailService', () => {
  let authState: BehaviorSubject<AdminAuthState>;
  let read: ReturnType<typeof vi.fn<DetailSource['read']>>;
  let service: ConstatDetailService;
  let latest: DetailState;

  beforeEach(() => {
    authState = new BehaviorSubject(ADMIN);
    read = vi.fn(async () => ({ master: { id: 'constat', userId: 'owner' }, scans: [] }));
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: CONSTAT_DETAIL_SOURCE, useValue: { read } },
        { provide: AuthService, useValue: { state$: authState.asObservable() } },
      ],
    });
    service = TestBed.inject(ConstatDetailService);
    latest = { status: 'idle', data: null };
    service.watch().subscribe((state) => (latest = state));
  });

  it('loads only the mirror-bound authoritative master path', async () => {
    await service.load('owner', 'constat', 'users/owner/constats/constat');
    expect(read).toHaveBeenCalledWith('owner', 'constat');
    expect(latest.status).toBe('success');
  });

  it('rejects invalid identifiers and mismatched source paths before Firestore', async () => {
    await service.load('owner', '../escape', 'users/owner/constats/../escape');
    expect(latest.status).toBe('not-found');
    await service.load('owner', 'constat', 'users/other/constats/constat');
    expect(read).not.toHaveBeenCalled();
    expect(latest.status).toBe('not-found');
  });

  it('maps missing, denied and unavailable reads safely', async () => {
    read.mockResolvedValueOnce(null);
    await service.load('owner', 'constat', 'users/owner/constats/constat');
    expect(latest.status).toBe('not-found');

    read.mockRejectedValueOnce({ code: 'permission-denied', message: 'private detail' });
    await service.load('owner', 'constat', 'users/owner/constats/constat');
    expect(latest.status).toBe('permission-denied');

    read.mockRejectedValueOnce(new Error('raw backend failure'));
    await service.load('owner', 'constat', 'users/owner/constats/constat');
    expect(latest.status).toBe('unavailable');
  });

  it('clears canonical detail on logout', async () => {
    await service.load('owner', 'constat', 'users/owner/constats/constat');
    authState.next({ status: 'unauthenticated', user: null, message: null });
    expect(latest).toEqual({ status: 'idle', data: null });
  });

  it('exposes no mutation operation', () => {
    const operations = Object.getOwnPropertyNames(ConstatDetailService.prototype);
    for (const forbidden of ['create', 'update', 'delete', 'approve', 'reject', 'write']) {
      expect(operations).not.toContain(forbidden);
    }
  });
});
