import { TestBed } from '@angular/core/testing';
import { describe, expect, it } from 'vitest';

import { environment as productionEnvironment } from '../../../environments/environment.prod';
import { environment as developmentEnvironment } from '../../../environments/environment';
import { FIREBASE_FUNCTIONS, FUNCTIONS_REGION, functionsClientPlan } from './firebase-client';

describe('Firebase Functions client', () => {
  it('uses the canonical region and development Functions emulator port', () => {
    expect(FUNCTIONS_REGION).toBe('us-central1');
    expect(functionsClientPlan(developmentEnvironment)).toEqual({
      region: 'us-central1',
      connectEmulator: true,
      emulatorHost: '127.0.0.1',
      emulatorPort: 5001,
    });
  });

  it('never connects the production client to an emulator', () => {
    expect(functionsClientPlan(productionEnvironment).connectEmulator).toBe(false);
  });

  it('returns the same centrally initialized Functions instance', () => {
    TestBed.resetTestingModule();
    const first = TestBed.inject(FIREBASE_FUNCTIONS);
    const second = TestBed.inject(FIREBASE_FUNCTIONS);
    expect(second).toBe(first);
    expect(first.app.name).toBe('axiora-admin');
  });
});
