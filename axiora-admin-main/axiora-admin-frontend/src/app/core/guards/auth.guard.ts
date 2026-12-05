import { inject } from '@angular/core';
import { CanActivateFn, Router } from '@angular/router';
import { map } from 'rxjs';

import { AuthService } from '../services/auth.service';

export const adminGuard: CanActivateFn = () => {
  const auth = inject(AuthService);
  const router = inject(Router);

  return auth.sessionState().pipe(
    map((state) => {
      if (state.status === 'authenticated') {
        return true;
      }
      return state.status === 'unauthorized'
        ? router.createUrlTree(['/access-denied'])
        : router.createUrlTree(['/login']);
    }),
  );
};

export const guestGuard: CanActivateFn = () => {
  const auth = inject(AuthService);
  const router = inject(Router);

  return auth.sessionState().pipe(
    map((state) => {
      if (state.status === 'authenticated') return router.createUrlTree(['/app']);
      if (state.status === 'mfa-challenge-required') return router.createUrlTree(['/mfa/challenge']);
      if (state.status === 'mfa-enrollment-required') return router.createUrlTree(['/mfa/enroll']);
      return true;
    }),
  );
};

export const mfaChallengeGuard: CanActivateFn = () => {
  const auth = inject(AuthService);
  const router = inject(Router);
  return auth.sessionState().pipe(
    map((state) => state.status === 'mfa-challenge-required'
      ? true
      : router.createUrlTree([state.status === 'authenticated' ? '/app' : '/login'])),
  );
};

export const mfaEnrollmentGuard: CanActivateFn = () => {
  const auth = inject(AuthService);
  const router = inject(Router);
  return auth.sessionState().pipe(
    map((state) => state.status === 'mfa-enrollment-required'
      ? true
      : router.createUrlTree([state.status === 'authenticated' ? '/app' : '/login'])),
  );
};
