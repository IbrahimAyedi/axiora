import { InjectionToken } from '@angular/core';
import { FirebaseApp, getApp, getApps, initializeApp } from 'firebase/app';
import { Auth, connectAuthEmulator, getAuth } from 'firebase/auth';
import { Firestore, connectFirestoreEmulator, getFirestore } from 'firebase/firestore';
import { Functions, connectFunctionsEmulator, getFunctions } from 'firebase/functions';
import { FirebaseStorage, connectStorageEmulator, getStorage } from 'firebase/storage';

import { environment } from '../../../environments/environment';
import { AxioraEnvironment } from '../../../environments/environment.model';

export const FUNCTIONS_REGION = 'us-central1';

export function functionsClientPlan(config: AxioraEnvironment): {
  readonly region: string;
  readonly connectEmulator: boolean;
  readonly emulatorHost: string;
  readonly emulatorPort: number;
} {
  return {
    region: FUNCTIONS_REGION,
    connectEmulator: config.emulators.enabled,
    emulatorHost: config.emulators.host,
    emulatorPort: config.emulators.functionsPort,
  };
}

interface FirebaseClientServices {
  app: FirebaseApp;
  auth: Auth;
  firestore: Firestore;
  functions: Functions;
  storage: FirebaseStorage;
}

let services: FirebaseClientServices | undefined;

function initializeFirebaseClient(): FirebaseClientServices {
  if (services) {
    return services;
  }

  const appName = 'axiora-admin';
  const options = environment.emulators.enabled
    ? {
        ...environment.firebase,
        projectId: environment.emulators.projectId,
        storageBucket: `${environment.emulators.projectId}.appspot.com`,
      }
    : environment.firebase;
  const app = getApps().some((candidate) => candidate.name === appName)
    ? getApp(appName)
    : initializeApp(options, appName);
  const auth = getAuth(app);
  const firestore = getFirestore(app);
  const functionsPlan = functionsClientPlan(environment);
  const functions = getFunctions(app, functionsPlan.region);
  const storage = getStorage(app);

  if (environment.emulators.enabled) {
    const emulator = environment.emulators;
    connectAuthEmulator(auth, `http://${emulator.host}:${emulator.authPort}`, {
      disableWarnings: true,
    });
    connectFirestoreEmulator(firestore, emulator.host, emulator.firestorePort);
    connectFunctionsEmulator(functions, functionsPlan.emulatorHost, functionsPlan.emulatorPort);
    connectStorageEmulator(storage, emulator.host, emulator.storagePort);
  }

  services = { app, auth, firestore, functions, storage };
  return services;
}

export const FIREBASE_AUTH = new InjectionToken<Auth>('FIREBASE_AUTH', {
  providedIn: 'root',
  factory: () => initializeFirebaseClient().auth,
});

export const FIRESTORE = new InjectionToken<Firestore>('FIRESTORE', {
  providedIn: 'root',
  factory: () => initializeFirebaseClient().firestore,
});

export const FIREBASE_FUNCTIONS = new InjectionToken<Functions>('FIREBASE_FUNCTIONS', {
  providedIn: 'root',
  factory: () => initializeFirebaseClient().functions,
});

export const FIREBASE_STORAGE = new InjectionToken<FirebaseStorage>('FIREBASE_STORAGE', {
  providedIn: 'root',
  factory: () => initializeFirebaseClient().storage,
});
