import { describe, expect, it } from 'vitest';

import { environment as development } from './environment';
import { environment as production } from './environment.prod';

// Public Firebase web client configuration pinned from smart_constat/lib/firebase_options.dart (web).
// scripts/firebase-config-check.mjs additionally compares against the live canonical file.
const CANONICAL = {
  apiKey: 'AIzaSyA3zGh9iYrUnL9t7ddNgcsATK-Pqnx1CKE',
  authDomain: 'axiora-01.firebaseapp.com',
  projectId: 'axiora-01',
  storageBucket: 'axiora-01.firebasestorage.app',
  messagingSenderId: '210003807293',
  appId: '1:210003807293:web:23f7ece6a16857bf41ae54',
} as const;

describe('Firebase web configuration consistency', () => {
  for (const [name, env] of [
    ['production', production],
    ['development', development],
  ] as const) {
    for (const [field, value] of Object.entries(CANONICAL)) {
      it(`${name} ${field} matches canonical`, () => {
        expect((env.firebase as unknown as Record<string, string>)[field]).toBe(value);
      });
    }
  }

  it('production apiKey matches the registered Web app', () => {
    expect(production.firebase.apiKey).toBe(CANONICAL.apiKey);
  });

  it('production never enables emulators; development uses the demo project', () => {
    expect(production.emulators.enabled).toBe(false);
    expect(development.emulators.enabled).toBe(true);
    expect(development.emulators.projectId).toBe('demo-axiora-01');
  });
});
