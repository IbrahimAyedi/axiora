import assert from 'node:assert/strict';
import { deleteApp, initializeApp } from 'firebase/app';
import { connectAuthEmulator, createUserWithEmailAndPassword, getAuth } from 'firebase/auth';
import {
  collection,
  connectFirestoreEmulator,
  deleteDoc,
  doc,
  documentId,
  getDoc,
  getDocs,
  getFirestore,
  limit,
  orderBy,
  query,
  updateDoc,
} from 'firebase/firestore';

const projectId = 'demo-axiora-01';
const password = 'EmulatorOnly!234';
const options = { apiKey: 'fake-api-key', projectId };

async function reset() {
  await fetch(`http://127.0.0.1:9099/emulator/v1/projects/${projectId}/accounts`, {
    method: 'DELETE',
  });
  await fetch(
    `http://127.0.0.1:8085/emulator/v1/projects/${projectId}/databases/(default)/documents`,
    { method: 'DELETE' },
  );
}

function encode(value) {
  if (value === null) return { nullValue: null };
  if (Array.isArray(value)) return { arrayValue: { values: value.map(encode) } };
  if (typeof value === 'object')
    return {
      mapValue: {
        fields: Object.fromEntries(Object.entries(value).map(([key, item]) => [key, encode(item)])),
      },
    };
  if (typeof value === 'number') return { integerValue: String(value) };
  if (typeof value === 'boolean') return { booleanValue: value };
  return { stringValue: value };
}

async function seed(path, fields) {
  const response = await fetch(
    `http://127.0.0.1:8085/v1/projects/${projectId}/databases/(default)/documents/${path}`,
    {
      method: 'PATCH',
      headers: { 'content-type': 'application/json', authorization: 'Bearer owner' },
      body: JSON.stringify({
        fields: Object.fromEntries(
          Object.entries(fields).map(([key, value]) => [key, encode(value)]),
        ),
      }),
    },
  );
  assert.equal(response.ok, true, `fixture seed failed: ${await response.text()}`);
}

function client(name) {
  const app = initializeApp(options, name);
  const auth = getAuth(app);
  const firestore = getFirestore(app);
  connectAuthEmulator(auth, 'http://127.0.0.1:9099', { disableWarnings: true });
  connectFirestoreEmulator(firestore, '127.0.0.1', 8085);
  return { app, auth, firestore };
}

async function identity(target, email, role) {
  const user = (await createUserWithEmailAndPassword(target.auth, email, password)).user;
  await seed(`users/${user.uid}`, {
    uid: user.uid,
    role,
    email,
    fullName: role === 'admin' ? 'Directory Admin' : 'Directory User',
    createdAt: '2026-10-08T10:00:00.000Z',
  });
  return user;
}

await reset();
const admin = client('step6a-admin');
const normal = client('step6a-normal');
const anonymous = client('step6a-anonymous');
const adminUser = await identity(admin, 'admin.step6a@example.test', 'admin');
const normalUser = await identity(normal, 'user.step6a@example.test', 'user');

await seed('users/directory-complete', {
  uid: 'directory-complete',
  firstName: 'Amina',
  lastName: 'Ben Ali',
  fullName: 'Amina Ben Ali',
  email: 'amina@example.test',
  phone: '+216 20 000 001',
  insuranceNumber: 'INS-DIRECTORY-1',
  createdAt: '2026-10-08T11:00:00.000Z',
});
await seed('users/directory-sparse', { uid: 'directory-sparse' });
await seed('users/directory-malformed', {
  uid: 'different-uid',
  fullName: 42,
  email: ['private', 'array'],
  role: 'superAdmin',
  createdAt: 'not-a-date',
});

const initial = await getDocs(
  query(collection(admin.firestore, 'users'), orderBy(documentId(), 'asc'), limit(50)),
);
const ids = initial.docs.map((snapshot) => snapshot.id);
assert.deepEqual(ids, [...ids].sort());
assert.ok(ids.includes('directory-complete'));
assert.ok(ids.includes('directory-sparse'));
assert.ok(ids.includes('directory-malformed'));
console.log('PASS exact-role admin lists users in stable UID order');

assert.equal((await getDoc(doc(admin.firestore, 'users', 'directory-complete'))).exists(), true);
assert.equal((await getDoc(doc(admin.firestore, 'users', 'missing-user'))).exists(), false);
console.log('PASS admin individual reads and missing-user state are safe');

await assert.rejects(
  getDocs(query(collection(normal.firestore, 'users'), limit(50))),
  (error) => error?.code === 'permission-denied',
);
await assert.rejects(
  getDoc(doc(normal.firestore, 'users', 'directory-complete')),
  (error) => error?.code === 'permission-denied',
);
assert.equal((await getDoc(doc(normal.firestore, 'users', normalUser.uid))).exists(), true);
await assert.rejects(
  getDocs(query(collection(anonymous.firestore, 'users'), limit(50))),
  (error) => error?.code === 'permission-denied',
);
console.log('PASS normal and unauthenticated callers cannot access the directory');

for (let index = 0; index < 55; index += 1) {
  const uid = `scale-user-${String(index).padStart(2, '0')}`;
  await seed(`users/${uid}`, { uid, fullName: `Scale User ${index}` });
}
const bounded = await getDocs(
  query(collection(admin.firestore, 'users'), orderBy(documentId(), 'asc'), limit(50)),
);
assert.equal(bounded.size, 50);
console.log('PASS user directory query is bounded to 50 documents');

await assert.rejects(
  updateDoc(doc(admin.firestore, 'users', 'directory-complete'), { role: 'admin' }),
  (error) => error?.code === 'permission-denied',
);
await assert.rejects(
  updateDoc(doc(admin.firestore, 'users', adminUser.uid), { role: 'user' }),
  (error) => error?.code === 'permission-denied',
);
await assert.rejects(
  deleteDoc(doc(admin.firestore, 'users', 'directory-complete')),
  (error) => error?.code === 'permission-denied',
);
console.log('PASS admin client has no user, role, delete, or account-management write path');

await Promise.all([admin, normal, anonymous].map(({ app }) => deleteApp(app)));
