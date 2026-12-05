import { bootstrapApplication } from '@angular/platform-browser';
import { provideBrowserGlobalErrorListeners } from '@angular/core';
import { provideRouter } from '@angular/router';
import { App } from './app/app';
import { routes } from './app/app.routes';
import { fastifyAdminProviders } from './app/core/services/fastify-admin.providers';

// Local demonstration only; no MFA enrollment/challenge routes in this configuration.
const fastifyRoutes = routes.filter(route => !route.path?.startsWith('mfa/')).map(route => route.path === 'app'
  ? { ...route, children: [...(route.children ?? []), {
    path: 'constats/:ownerUid/:constatId', loadComponent: () => import('./app/pages/constats/constats-page.component')
      .then(module => module.ConstatsPageComponent)
  }, {
    path: 'submitted', loadComponent: () => import('./app/pages/constats/submitted-constats-page.component')
      .then(module => module.SubmittedConstatsPageComponent)
  }] } : route);
bootstrapApplication(App, { providers: [provideBrowserGlobalErrorListeners(),
  provideRouter(fastifyRoutes), ...fastifyAdminProviders()] })
  .catch(() => console.error('Initialisation Admin impossible.'));
