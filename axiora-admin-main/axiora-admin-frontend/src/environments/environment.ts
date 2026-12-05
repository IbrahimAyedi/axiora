import { AxioraEnvironment } from './environment.model';

// Development builds intentionally use the canonical local emulator project.
// Use the production Angular configuration to connect to real Firebase.
export const environment: AxioraEnvironment = {
  production: false,
  requireAdminTotp: false,
  firebase: {
    apiKey: 'AIzaSyA3zGh9iYrUnL9t7ddNgcsATK-Pqnx1CKE',
    appId: '1:210003807293:web:23f7ece6a16857bf41ae54',
    messagingSenderId: '210003807293',
    projectId: 'axiora-01',
    authDomain: 'axiora-01.firebaseapp.com',
    storageBucket: 'axiora-01.firebasestorage.app',
    measurementId: 'G-QMQYH28RSJ',
  },
  emulators: {
    enabled: true,
    host: '127.0.0.1',
    projectId: 'demo-axiora-01',
    authPort: 9099,
    firestorePort: 8085,
    functionsPort: 5001,
    storagePort: 9199,
  },
};
