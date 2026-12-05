import { TestBed } from '@angular/core/testing';
import { BehaviorSubject } from 'rxjs';
import { beforeEach, describe, expect, it, vi } from 'vitest';

import { InsuranceChangeRequestView } from '../models/insurance-change-request.model';
import { AdminAuthState, AuthService } from './auth.service';
import {
  INSURANCE_REVIEW_CALLER,
  InsuranceChangeReviewService,
  InsuranceReviewClientError,
  InsuranceReviewRequest,
  isInsuranceReviewEligible,
  mapInsuranceReviewError,
  mapInsuranceReviewResponse,
} from './insurance-change-review.service';

const ADMIN: AdminAuthState = {
  status: 'authenticated',
  user: { uid: 'admin-1', email: 'admin@example.test', displayName: 'Admin', role: 'admin' },
  message: null,
};
const SIGNED_OUT: AdminAuthState = { status: 'unauthenticated', user: null, message: null };

describe('InsuranceChangeReviewService', () => {
  let authState: BehaviorSubject<AdminAuthState>;
  let approve: ReturnType<typeof vi.fn<(request: InsuranceReviewRequest) => Promise<unknown>>>;
  let reject: ReturnType<typeof vi.fn<(request: InsuranceReviewRequest) => Promise<unknown>>>;
  let service: InsuranceChangeReviewService;

  beforeEach(() => {
    authState = new BehaviorSubject(ADMIN);
    approve = vi.fn();
    reject = vi.fn();
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        { provide: INSURANCE_REVIEW_CALLER, useValue: { approve, reject } },
        { provide: AuthService, useValue: { state$: authState.asObservable() } },
      ],
    });
    service = TestBed.inject(InsuranceChangeReviewService);
  });

  it('sends the exact approval request and maps success', async () => {
    approve.mockResolvedValue({ success: true, idempotent: false });
    await expect(service.approve(' request-1 ')).resolves.toEqual({
      decision: 'approved',
      idempotent: false,
    });
    expect(approve).toHaveBeenCalledWith({ requestId: 'request-1' });
  });

  it('sends a trimmed required rejection comment with no invented maximum', async () => {
    const comment = 'R'.repeat(10_000);
    reject.mockResolvedValue({ success: true, idempotent: false });
    await service.reject('request-1', ` ${comment} `);
    expect(reject).toHaveBeenCalledWith({ requestId: 'request-1', adminComment: comment });
  });

  it('blocks an empty rejection before the callable', async () => {
    await expect(service.reject('request-1', '   ')).rejects.toMatchObject({ kind: 'invalid' });
    expect(reject).not.toHaveBeenCalled();
  });

  it('shares one active operation to prevent double submission', async () => {
    let resolve!: (value: unknown) => void;
    approve.mockReturnValue(new Promise((done) => (resolve = done)));
    const first = service.approve('request-1');
    const second = service.approve('request-1');
    expect(second).toBe(first);
    expect(approve).toHaveBeenCalledTimes(1);
    resolve({ success: true, idempotent: false });
    await first;
  });

  it('clears action state when authentication is lost', async () => {
    approve.mockResolvedValue({ success: true, idempotent: false });
    await service.approve('request-1');
    let latest: unknown;
    service.watch().subscribe((state) => (latest = state));
    authState.next(SIGNED_OUT);
    expect(latest).toEqual({ status: 'idle', result: null });
  });

  it('has no direct datastore mutation surface', () => {
    const operations = Object.getOwnPropertyNames(InsuranceChangeReviewService.prototype);
    for (const forbidden of ['create', 'update', 'delete', 'setDoc', 'updateDoc']) {
      expect(operations).not.toContain(forbidden);
    }
  });
});

describe('insurance review contract mapping', () => {
  it('accepts only the canonical non-idempotent success response', () => {
    expect(mapInsuranceReviewResponse({ success: true, idempotent: false })).toBeUndefined();
    expect(mapInsuranceReviewResponse({ success: true, decision: 'approved', idempotent: true }, 'approved')).toBeUndefined();
    expect(() => mapInsuranceReviewResponse({ success: true, idempotent: true })).toThrow(
      InsuranceReviewClientError,
    );
  });

  it.each([
    ['functions/invalid-argument', 'invalid'],
    ['functions/unauthenticated', 'denied'],
    ['functions/permission-denied', 'denied'],
    ['functions/not-found', 'not-found'],
    ['functions/failed-precondition', 'stale'],
    ['functions/already-exists', 'conflict'],
    ['functions/aborted', 'conflict'],
    ['functions/internal', 'unavailable'],
  ])('maps %s to a safe %s error', (code, kind) => {
    const mapped = mapInsuranceReviewError({ code, message: 'private backend detail' });
    expect(mapped.kind).toBe(kind);
    expect(mapped.message).not.toContain('private backend detail');
  });

  it('permits only well-formed pending requests', () => {
    const request = { status: 'pending', malformed: false } as InsuranceChangeRequestView;
    expect(isInsuranceReviewEligible(request)).toBe(true);
    expect(isInsuranceReviewEligible({ ...request, status: 'approved' })).toBe(false);
    expect(isInsuranceReviewEligible({ ...request, malformed: true })).toBe(false);
    expect(isInsuranceReviewEligible(null)).toBe(false);
  });
});
