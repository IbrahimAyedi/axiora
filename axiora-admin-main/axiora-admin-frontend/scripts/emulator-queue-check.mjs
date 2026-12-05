import assert from 'node:assert/strict';
import { deleteApp, initializeApp } from 'firebase/app';
import {
  connectAuthEmulator,
  createUserWithEmailAndPassword,
  getAuth,
  signOut,
} from 'firebase/auth';
import { collection, connectFirestoreEmulator, getDocs, getFirestore } from 'firebase/firestore';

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

async function seed(path, fields) {
  const body = {
    fields: Object.fromEntries(Object.entries(fields).map(([key, value]) => [key, encode(value)])),
  };
  const response = await fetch(
    `http://127.0.0.1:8085/v1/projects/${projectId}/databases/(default)/documents/${path}`,
    {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json', Authorization: 'Bearer owner' },
      body: JSON.stringify(body),
    },
  );
  assert.equal(response.ok, true, `fixture seed failed: ${await response.text()}`);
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

function createClient(name) {
  const app = initializeApp(options, name);
  const auth = getAuth(app);
  const firestore = getFirestore(app);
  connectAuthEmulator(auth, 'http://127.0.0.1:9099', { disableWarnings: true });
  connectFirestoreEmulator(firestore, '127.0.0.1', 8085);
  return { app, auth, firestore };
}

await reset();
const admin = createClient('step2-admin');
const normal = createClient('step2-normal');
const anonymous = createClient('step2-anonymous');
const adminCredential = await createUserWithEmailAndPassword(
  admin.auth,
  'admin.step2@example.test',
  password,
);
const normalCredential = await createUserWithEmailAndPassword(
  normal.auth,
  'user.step2@example.test',
  password,
);
await seed(`users/${adminCredential.user.uid}`, {
  uid: adminCredential.user.uid,
  role: 'admin',
  firstName: 'Admin',
  lastName: 'Queue',
});
await seed(`users/${normalCredential.user.uid}`, {
  uid: normalCredential.user.uid,
  role: 'user',
  firstName: 'Normal',
  lastName: 'User',
});

assert.equal((await getDocs(collection(admin.firestore, 'approved_constats'))).empty, true);
console.log('PASS admin reads deterministic empty queue');

await seed('approved_constats/valid-constat', {
  id: 'valid-constat',
  userId: 'owner-a',
  ownerUid: 'owner-a',
  approverUid: 'party-b',
  referenceNumber: 'AX-2026-001',
  status: 'submitted',
  approvalStatus: 'accepted',
  adminReviewStatus: null,
  createdAt: '2026-10-07T09:00:00.000Z',
  submittedAt: '2026-10-07T09:30:00.000Z',
  driverSnapshot: { fullName: 'Amina Ben Ali' },
  partyBDriverSnapshot: { fullName: 'Karim Trabelsi' },
  vehicleSnapshot: { brand: 'Peugeot', model: '208', plateNumber: '123 TUN 4567' },
  photoScanIds: ['scan-1'],
  supportingDocumentScanIds: [],
  sourceMasterPath: 'users/owner-a/constats/valid-constat',
  backendSchemaVersion: 1,
});
await seed('approved_constats/approved-constat', {
  id: 'approved-constat',
  userId: 'owner-c',
  ownerUid: 'owner-c',
  approverUid: 'party-d',
  referenceNumber: 'AX-2026-002',
  status: 'submitted',
  approvalStatus: 'accepted',
  adminReviewStatus: 'approved',
  adminReviewedAt: '2026-10-07T11:00:00.000Z',
  createdAt: '2026-10-06T10:00:00.000Z',
  submittedAt: '2026-10-06T10:30:00.000Z',
});
await seed('approved_constats/optional-fields-absent', {
  id: 'optional-fields-absent',
  userId: 'owner-e',
  ownerUid: 'owner-e',
  approverUid: 'party-f',
  status: 'submitted',
  approvalStatus: 'accepted',
  createdAt: 'malformed-but-non-critical',
});

const adminQueue = await getDocs(collection(admin.firestore, 'approved_constats'));
assert.equal(adminQueue.size, 3);
console.log('PASS admin reads queue fixtures');
await assert.rejects(
  getDocs(collection(normal.firestore, 'approved_constats')),
  (error) => error?.code === 'permission-denied',
);
console.log('PASS normal user read blocked');
await assert.rejects(
  getDocs(collection(anonymous.firestore, 'approved_constats')),
  (error) => error?.code === 'permission-denied',
);
console.log('PASS unauthenticated read blocked');

await signOut(admin.auth);
await signOut(normal.auth);
await Promise.all([deleteApp(admin.app), deleteApp(normal.app), deleteApp(anonymous.app)]);
