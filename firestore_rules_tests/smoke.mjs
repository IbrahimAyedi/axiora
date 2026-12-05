import { readFile } from 'node:fs/promises';
import { initializeTestEnvironment } from '@firebase/rules-unit-testing';
import { doc, getDoc, setDoc } from 'firebase/firestore';

const projectId = 'demo-axiora-01';
const rules = await readFile(new URL('./smoke.rules', import.meta.url), 'utf8');
const environment = await initializeTestEnvironment({
  projectId,
  firestore: {
    host: '127.0.0.1',
    port: 8085,
    rules,
  },
});

try {
  const firestore = environment.authenticatedContext('local-only').firestore();
  const reference = doc(firestore, 'smoke', 'local-only');
  await setDoc(reference, { local: true });
  const snapshot = await getDoc(reference);
  if (!snapshot.exists() || snapshot.data().local !== true) {
    throw new Error('Local Firestore smoke document did not round-trip.');
  }
  console.log('LOCAL_FIRESTORE_SMOKE_PASS');
} finally {
  await environment.cleanup();
}
