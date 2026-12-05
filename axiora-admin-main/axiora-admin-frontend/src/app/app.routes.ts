import { Routes } from '@angular/router';

import { adminGuard, guestGuard, mfaChallengeGuard, mfaEnrollmentGuard } from './core/guards/auth.guard';
import { ShellComponent } from './layout/shell/shell.component';

export const routes: Routes = [
  {
    path: 'login',
    loadComponent: () =>
      import('./pages/login/login-page.component').then((module) => module.LoginPageComponent),
    canActivate: [guestGuard],
  },
  {
    path: 'access-denied',
    loadComponent: () =>
      import('./pages/access-denied/access-denied.component').then(
        (module) => module.AccessDeniedComponent,
      ),
  },
  {
    path: 'mfa/challenge',
    canActivate: [mfaChallengeGuard],
    loadComponent: () => import('./pages/mfa/mfa-challenge.component').then((module) => module.MfaChallengeComponent),
  },
  {
    path: 'mfa/enroll',
    canActivate: [mfaEnrollmentGuard],
    loadComponent: () => import('./pages/mfa/mfa-enrollment.component').then((module) => module.MfaEnrollmentComponent),
  },
  {
    path: 'app',
    component: ShellComponent,
    canActivate: [adminGuard],
    children: [
      {
        path: '',
        pathMatch: 'full',
        redirectTo: 'constats',
      },
      {
        path: 'dashboard',
        loadComponent: () =>
          import('./pages/dashboard/dashboard-page.component').then(
            (module) => module.DashboardPageComponent,
          ),
      },
      {
        path: 'constats',
        loadComponent: () =>
          import('./pages/constats/constats-page.component').then(
            (module) => module.ConstatsPageComponent,
          ),
      },
      {
        path: 'constats/:constatId',
        loadComponent: () =>
          import('./pages/constats/constats-page.component').then(
            (module) => module.ConstatsPageComponent,
          ),
      },
      {
        path: 'insurance',
        loadComponent: () =>
          import('./pages/insurance/insurance-page.component').then(
            (module) => module.InsurancePageComponent,
          ),
      },
      {
        path: 'insurance/:requestId',
        loadComponent: () =>
          import('./pages/insurance/insurance-page.component').then(
            (module) => module.InsurancePageComponent,
          ),
      },
      {
        path: 'users',
        loadComponent: () =>
          import('./pages/users/users-page.component').then((module) => module.UsersPageComponent),
      },
      {
        path: 'users/:userId',
        loadComponent: () =>
          import('./pages/users/users-page.component').then((module) => module.UsersPageComponent),
      },
      {
        path: 'notifications',
        loadComponent: () =>
          import('./pages/notifications/notifications-page.component').then(
            (module) => module.NotificationsPageComponent,
          ),
      },
    ],
  },
  {
    path: '',
    pathMatch: 'full',
    redirectTo: 'app',
  },
  {
    path: '**',
    redirectTo: 'app',
  },
];
