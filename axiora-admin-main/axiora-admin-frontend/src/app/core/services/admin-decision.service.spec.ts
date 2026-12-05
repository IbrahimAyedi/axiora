import { TestBed } from '@angular/core/testing';
import { BehaviorSubject } from 'rxjs';
import { beforeEach, describe, expect, it, vi } from 'vitest';

import { ConstatDetailView } from '../models/constat-detail.model';
import {
  ADMIN_DECISION_CALLER,
  AdminDecisionClientError,
  AdminDecisionRequest,
  AdminDecisionService,
  isAdminDecisionEligible,
  mapAdminDecisionError,
  mapAdminDecisionResponse,
} from './admin-decision.service';
import { AdminAuthState, AuthService } from './auth.service';

const ADMIN: AdminAuthState = {
  status: 'authenticated',
  user: { uid: 'admin-1', email: 'admin@example.test', displayName: 'Admin', role: 'admin' },
  message: null,
};
const SIGNED_OUT: AdminAuthState = { status: 'unauthenticated', user: null, message: null };

describe('AdminDecisionService', () => {
  let authState: BehaviorSubject<AdminAuthState>;
  let decide: ReturnType<typeof vi.fn<(request: AdminDecisionRequest) => Promise<unknown>>>;
  let service: AdminDecisionService;

  beforeEach(() => {
    authState = new BehaviorSubject(ADMIN);
    decide = vi.fn();
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: ADMIN_DECISION_CALLER, useValue: { decide } },
        { provide: AuthService, useValue: { state$: authState.asObservable() } },
      ],
    });
    service = TestBed.inject(AdminDecisionService);
  });

  it('sends the exact approval request and maps a new decision', async () => {
    decide.mockResolvedValue({ success: true, idempotent: false, decision: 'approved' });
    await expect(service.approve('  constat-1  ')).resolves.toEqual({
      decision: 'approved',
      idempotent: false,
    });
    expect(decide).toHaveBeenCalledWith({ constatId: 'constat-1', decision: 'approved' });
  });

  it('trims a rejection reason without imposing a client-only maximum', async () => {
    const longReason = 'x'.repeat(10_000);
    decide.mockResolvedValue({ success: true, idempotent: false, decision: 'rejected' });
    await service.reject('constat-1', `  ${longReason}  `);
    expect(decide).toHaveBeenCalledWith({
      constatId: 'constat-1',
      decision: 'rejected',
      comment: longReason,
    });
  });

  it('blocks an empty rejection reason before calling Firebase', async () => {
    await expect(service.reject('constat-1', '   ')).rejects.toMatchObject({ kind: 'invalid' });
    expect(decide).not.toHaveBeenCalled();
  });

  it('shares the active promise so a double submit invokes the callable once', async () => {
    let resolve!: (value: unknown) => void;
    decide.mockReturnValue(new Promise((done) => (resolve = done)));
    const first = service.approve('constat-1');
    const second = service.approve('constat-1');
    expect(second).toBe(first);
    expect(decide).toHaveBeenCalledTimes(1);
    resolve({ success: true, idempotent: false, decision: 'approved' });
    await first;
  });

  it('clears sensitive decision state when authentication is lost', async () => {
    decide.mockResolvedValue({ success: true, idempotent: false, decision: 'approved' });
    await service.approve('constat-1');
    let latest: unknown;
    service.watch().subscribe((state) => (latest = state));
    authState.next(SIGNED_OUT);
    expect(latest).toEqual({ status: 'idle', result: null });
  });

  it('does not expose direct Firestore mutation methods', () => {
    const operations = Object.getOwnPropertyNames(AdminDecisionService.prototype);
    for (const forbidden of ['create', 'update', 'delete', 'setDoc', 'updateDoc']) {
      expect(operations).not.toContain(forbidden);
    }
  });
});

describe('admin decision contract mapping', () => {
  it('maps an idempotent response from existingDecision', () => {
    expect(
      mapAdminDecisionResponse({
        success: true,
        idempotent: true,
        existingDecision: 'rejected',
      }),
    ).toEqual({ decision: 'rejected', idempotent: true });
  });

  it('rejects malformed callable responses', () => {
    expect(() => mapAdminDecisionResponse({ success: true, decision: 'approved' })).toThrow(
      AdminDecisionClientError,
    );
  });

  it.each([
    ['functions/invalid-argument', 'invalid'],
    ['functions/unauthenticated', 'denied'],
    ['functions/permission-denied', 'denied'],
    ['functions/not-found', 'not-found'],
    ['functions/aborted', 'conflict'],
    ['functions/failed-precondition', 'stale'],
    ['functions/internal', 'unavailable'],
  ])('maps %s to a safe %s error', (code, kind) => {
    const mapped = mapAdminDecisionError({ code, message: 'sensitive backend detail' });
    expect(mapped.kind).toBe(kind);
    expect(mapped.message).not.toContain('sensitive backend detail');
  });

  it('only permits canonical pending submitted/accepted details', () => {
    const detail = {
      status: 'submitted',
      approvalStatus: 'accepted',
      adminReviewStatus: 'pending',
    } as ConstatDetailView;
    expect(isAdminDecisionEligible(detail)).toBe(true);
    expect(isAdminDecisionEligible({ ...detail, adminReviewStatus: 'approved' })).toBe(false);
    expect(isAdminDecisionEligible({ ...detail, approvalStatus: 'pending' })).toBe(false);
    expect(isAdminDecisionEligible(null)).toBe(false);
  });
});
