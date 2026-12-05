import assert from 'node:assert/strict';
import { initializeApp, deleteApp } from 'firebase/app';
import {
  connectAuthEmulator,
  createUserWithEmailAndPassword,
  getAuth,
  onAuthStateChanged,
  signInWithEmailAndPassword,
  signOut,
} from 'firebase/auth';
import {
  connectFirestoreEmulator,
  doc,
  getDoc,
  getFirestore,
  updateDoc,
} from 'firebase/firestore';

const projectId = 'demo-axiora-01';
const password = 'EmulatorOnly!234';
const options = { apiKey: 'fake-api-key', projectId };

async function resetEmulators() {
  await fetch(`http://127.0.0.1:9099/emulator/v1/projects/${projectId}/accounts`, {
    method: 'DELETE',
  });
  await fetch(
    `http://127.0.0.1:8085/emulator/v1/projects/${projectId}/databases/(default)/documents`,
    { method: 'DELETE' },
  );
}

async function seedProfile(uid, fields) {
  const encodedUid = encodeURIComponent(uid);
  const body = {
    fields: Object.fromEntries(
      Object.entries({ uid, ...fields }).map(([key, value]) => [key, { stringValue: value }]),
    ),
  };
  const response = await fetch(
    `http://127.0.0.1:8085/v1/projects/${projectId}/databases/(default)/documents/users/${encodedUid}`,
    {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json', Authorization: 'Bearer owner' },
      body: JSON.stringify(body),
    },
  );
  assert.equal(response.ok, true, `profile seed failed: ${await response.text()}`);
}

function client(name) {
  const app = initializeApp(options, name);
  const auth = getAuth(app);
  const firestore = getFirestore(app);
  connectAuthEmulator(auth, 'http://127.0.0.1:9099', { disableWarnings: true });
  connectFirestoreEmulator(firestore, '127.0.0.1', 8085);
  return { app, auth, firestore };
}

async function createAccount(name, email, profile) {
  const value = client(name);
  const credential = await createUserWithEmailAndPassword(value.auth, email, password);
  if (profile) await seedProfile(credential.user.uid, profile);
  await signOut(value.auth);
  return { ...value, uid: credential.user.uid, email };
}

await resetEmulators();
const admin = await createAccount('step1-admin', 'admin.step1@example.test', {
  role: 'admin',
  firstName: 'Admin',
  lastName: 'Emulator',
});
const normal = await createAccount('step1-user', 'user.step1@example.test', {
  role: 'user',
  firstName: 'Normal',
  lastName: 'User',
});
const missing = await createAccount('step1-missing', 'missing.step1@example.test');

await signInWithEmailAndPassword(admin.auth, admin.email, password);
const adminProfile = await getDoc(doc(admin.firestore, 'users', admin.uid));
assert.equal(adminProfile.exists(), true);
assert.equal(adminProfile.data().role, 'admin');
console.log('PASS admin Firebase login and exact role');

const restoredUid = await new Promise((resolve, reject) => {
  const timeout = setTimeout(() => reject(new Error('auth observer timeout')), 3000);
  const unsubscribe = onAuthStateChanged(admin.auth, (user) => {
    if (!user) return;
    clearTimeout(timeout);
    unsubscribe();
    resolve(user.uid);
  }, reject);
});
assert.equal(restoredUid, admin.uid);
console.log('PASS existing Firebase session observed');

await signInWithEmailAndPassword(normal.auth, normal.email, password);
const normalProfile = await getDoc(doc(normal.firestore, 'users', normal.uid));
assert.equal(normalProfile.data().role === 'admin', false);
console.log('PASS authenticated non-admin denied by role contract');

await assert.rejects(
  updateDoc(doc(normal.firestore, 'users', normal.uid), { role: 'admin' }),
  (error) => error?.code === 'permission-denied',
);
console.log('PASS client role escalation denied by Firestore rules');

await signInWithEmailAndPassword(missing.auth, missing.email, password);
const missingProfile = await getDoc(doc(missing.firestore, 'users', missing.uid));
assert.equal(missingProfile.exists(), false);
console.log('PASS missing users/{uid} profile denied by contract');

await assert.rejects(
  signInWithEmailAndPassword(normal.auth, normal.email, 'incorrect-password'),
  (error) =>
    error?.code === 'auth/invalid-credential' || error?.code === 'auth/wrong-password',
);
console.log('PASS invalid password denied');

await signOut(admin.auth);
assert.equal(admin.auth.currentUser, null);
console.log('PASS logout clears Firebase session');

await Promise.all([deleteApp(admin.app), deleteApp(normal.app), deleteApp(missing.app)]);
