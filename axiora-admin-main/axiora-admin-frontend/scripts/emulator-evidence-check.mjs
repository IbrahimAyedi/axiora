import assert from 'node:assert/strict';
import { deleteApp, initializeApp } from 'firebase/app';
import { connectAuthEmulator, createUserWithEmailAndPassword, getAuth } from 'firebase/auth';
import { connectFirestoreEmulator, doc, getDoc, getFirestore } from 'firebase/firestore';
import { connectFunctionsEmulator, getFunctions, httpsCallable } from 'firebase/functions';

const projectId = 'demo-axiora-01';
const password = 'EmulatorOnly!234';
const options = { apiKey: 'fake-api-key', projectId, storageBucket: `${projectId}.appspot.com` };
const png =
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a5YkAAAAASUVORK5CYII=';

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
  if (typeof value === 'number')
    return Number.isInteger(value) ? { integerValue: String(value) } : { doubleValue: value };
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
  const auth = getAuth(app),
    firestore = getFirestore(app),
    functions = getFunctions(app, 'us-central1');
  connectAuthEmulator(auth, 'http://127.0.0.1:9099', { disableWarnings: true });
  connectFirestoreEmulator(firestore, '127.0.0.1', 8085);
  connectFunctionsEmulator(functions, '127.0.0.1', 5001);
  return {
    app,
    auth,
    firestore,
    upload: httpsCallable(functions, 'uploadConstatEvidence'),
    read: httpsCallable(functions, 'readConstatEvidence'),
  };
}

async function expectCode(action, code) {
  await assert.rejects(
    action,
    (error) => error?.code === `functions/${code}`,
    `expected functions/${code}`,
  );
}

await reset();
const owner = client('step3-owner'),
  admin = client('step3-admin'),
  normal = client('step3-normal'),
  anonymous = client('step3-anonymous');
const ownerUser = (
  await createUserWithEmailAndPassword(owner.auth, 'owner.step3@example.test', password)
).user;
const adminUser = (
  await createUserWithEmailAndPassword(admin.auth, 'admin.step3@example.test', password)
).user;
const normalUser = (
  await createUserWithEmailAndPassword(normal.auth, 'user.step3@example.test', password)
).user;
await seed(`users/${ownerUser.uid}`, { uid: ownerUser.uid, role: 'user' });
await seed(`users/${adminUser.uid}`, { uid: adminUser.uid, role: 'admin' });
await seed(`users/${normalUser.uid}`, { uid: normalUser.uid, role: 'user' });

const constatId = 'step3-constat',
  scanId = 'photo-1';
const masterPath = `users/${ownerUser.uid}/constats/${constatId}`;
await seed(masterPath, {
  id: constatId,
  userId: ownerUser.uid,
  referenceNumber: 'STEP3-SYNTHETIC',
  status: 'draft',
  approvalStatus: 'none',
  photoScanIds: [scanId],
  supportingDocumentScanIds: [],
  createdAt: '2026-10-08T10:00:00.000Z',
  updatedAt: '2026-10-08T10:00:00.000Z',
});
const uploaded = (
  await owner.upload({
    constatId,
    scanId,
    base64: png,
    source: 'camera',
    label: 'Avant',
    extractedData: { damageDetected: true, totalDetections: 1 },
  })
).data;
assert.equal(uploaded.evidence.contentType, 'image/png');

const acceptedMaster = {
  id: constatId,
  userId: ownerUser.uid,
  referenceNumber: 'STEP3-SYNTHETIC',
  status: 'submitted',
  approvalStatus: 'accepted',
  approvalRequestedToUid: 'assigned-party-b',
  partyBConfirmedByUid: 'assigned-party-b',
  photoScanIds: [scanId],
  supportingDocumentScanIds: [],
  photoScansSnapshot: [uploaded],
  createdAt: '2026-10-08T10:00:00.000Z',
  updatedAt: '2026-10-08T10:05:00.000Z',
  submittedAt: '2026-10-08T10:01:00.000Z',
};
await seed(masterPath, acceptedMaster);
await seed(`approved_constats/${constatId}`, {
  ...acceptedMaster,
  ownerUid: ownerUser.uid,
  sourceMasterPath: masterPath,
  mirroredAt: '2026-10-08T10:06:00.000Z',
  backendSchemaVersion: 1,
});

const request = { ownerUid: ownerUser.uid, constatId, scanId };
const result = (await admin.read(request)).data;
assert.equal(result.base64, png);
assert.equal(result.contentType, 'image/png');
console.log('PASS valid admin reads canonical evidence');

await expectCode(normal.read(request), 'permission-denied');
console.log('PASS unrelated normal user evidence read denied');
await expectCode(anonymous.read(request), 'unauthenticated');
console.log('PASS unauthenticated evidence read denied');
await expectCode(admin.read({ ...request, constatId: '../invalid' }), 'invalid-argument');
console.log('PASS invalid constat ID rejected safely');
await expectCode(admin.read({ ...request, scanId: 'not-linked' }), 'failed-precondition');
console.log('PASS invalid evidence ID rejected safely');
await expectCode(admin.read({ ownerUid: ownerUser.uid }), 'invalid-argument');
console.log('PASS malformed payload rejected safely');

await seed(masterPath, {
  ...acceptedMaster,
  photoScanIds: [scanId, 'missing'],
  photoScansSnapshot: [uploaded],
});
await expectCode(admin.read({ ...request, scanId: 'missing' }), 'not-found');
console.log('PASS missing evidence object returns not-found');

const mismatched = structuredClone(uploaded);
mismatched.evidence.sha256 = 'b'.repeat(64);
await seed(masterPath, { ...acceptedMaster, photoScansSnapshot: [mismatched] });
await expectCode(admin.read(request), 'failed-precondition');
console.log('PASS checksum mismatch fails closed');

await seed(masterPath, acceptedMaster);
const adminMaster = await getDoc(
  doc(admin.firestore, 'users', ownerUser.uid, 'constats', constatId),
);
assert.equal(adminMaster.exists(), true);
await assert.rejects(
  getDoc(doc(normal.firestore, 'users', ownerUser.uid, 'constats', constatId)),
  (error) => error?.code === 'permission-denied',
);
console.log('PASS master detail is admin-readable and normal-user denied');

await expectCode(
  owner.upload({
    constatId: 'unsupported',
    scanId: 'svg',
    base64: Buffer.from('<svg/>').toString('base64'),
  }),
  'invalid-argument',
);
console.log('PASS unsupported active MIME upload rejected');

await Promise.all([owner, admin, normal, anonymous].map(({ app }) => deleteApp(app)));
