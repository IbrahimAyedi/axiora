import { TestBed } from '@angular/core/testing';
import { Router, UrlTree, provideRouter } from '@angular/router';
import { Observable, firstValueFrom, of } from 'rxjs';
import { describe, expect, it } from 'vitest';

import { AdminAuthStatus, AuthService } from '../services/auth.service';
import { adminGuard, guestGuard, mfaChallengeGuard, mfaEnrollmentGuard } from './auth.guard';

describe('administrator route gates', () => {
  function evaluate(status: AdminAuthStatus, guard: typeof adminGuard) {
    TestBed.resetTestingModule();
    TestBed.configureTestingModule({
      providers: [
        provideRouter([]),
        { provide: AuthService, useValue: { sessionState: () => of({ status, user: null, message: null }) } },
      ],
    });
    const outcome = TestBed.runInInjectionContext(() => guard({} as never, {} as never));
    return firstValueFrom(outcome as Observable<boolean | UrlTree>);
  }

  it.each(['mfa-challenge-required', 'mfa-enrollment-required', 'mfa-sign-in-required'] as const)(
    'never exposes the protected shell for %s',
    async (status) => {
      const result = await evaluate(status, adminGuard);
      expect(result).toBeInstanceOf(UrlTree);
      expect(TestBed.inject(Router).serializeUrl(result as UrlTree)).toBe('/login');
    },
  );

  it('allows the shell only after complete authorization', async () => {
    expect(await evaluate('authenticated', adminGuard)).toBe(true);
  });

  it('routes an unresolved challenge away from login and other MFA screens', async () => {
    const result = await evaluate('mfa-challenge-required', guestGuard);
    expect(TestBed.inject(Router).serializeUrl(result as UrlTree)).toBe('/mfa/challenge');
    expect(await evaluate('mfa-challenge-required', mfaChallengeGuard)).toBe(true);
    expect(await evaluate('mfa-challenge-required', mfaEnrollmentGuard)).toBeInstanceOf(UrlTree);
  });

  it('allows enrollment only for the enrollment-required state', async () => {
    expect(await evaluate('mfa-enrollment-required', mfaEnrollmentGuard)).toBe(true);
    expect(await evaluate('unauthenticated', mfaEnrollmentGuard)).toBeInstanceOf(UrlTree);
  });
});
