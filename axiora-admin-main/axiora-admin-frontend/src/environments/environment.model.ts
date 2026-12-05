import { FirebaseOptions } from 'firebase/app';

export interface AxioraEnvironment {
  production: boolean;
  requireAdminTotp: boolean;
  firebase: FirebaseOptions;
  emulators: {
    enabled: boolean;
    host: string;
    projectId: string;
    authPort: number;
    firestorePort: number;
    functionsPort: number;
    storagePort: number;
  };
}
