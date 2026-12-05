import assert from 'node:assert/strict';
import { deleteApp, initializeApp } from 'firebase/app';
import { connectAuthEmulator, createUserWithEmailAndPassword, getAuth } from 'firebase/auth';
import {
  collection,
  connectFirestoreEmulator,
  doc,
  getDoc,
  getDocs,
  getFirestore,
  limit,
  orderBy,
  query,
  updateDoc,
} from 'firebase/firestore';
import { connectFunctionsEmulator, getFunctions, httpsCallable } from 'firebase/functions';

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
  const functions = getFunctions(app, 'us-central1');
  connectAuthEmulator(auth, 'http://127.0.0.1:9099', { disableWarnings: true });
  connectFirestoreEmulator(firestore, '127.0.0.1', 8085);
  connectFunctionsEmulator(functions, '127.0.0.1', 5001);
  return {
    app,
    auth,
    firestore,
    approve: httpsCallable(functions, 'approveInsuranceChange'),
    reject: httpsCallable(functions, 'rejectInsuranceChange'),
  };
}

async function identity(target, email, role) {
  const user = (await createUserWithEmailAndPassword(target.auth, email, password)).user;
  await seed(`users/${user.uid}`, { uid: user.uid, role, email });
  return user;
}

async function expectCode(action, code) {
  await assert.rejects(
    action,
    (error) => error?.code === `functions/${code}`,
    `expected functions/${code}`,
  );
}

let sequence = 0;
async function insuranceRequest(
  id,
  { status = 'pending', newMappingUid = null, oldMappingUid = undefined } = {},
) {
  sequence += 1;
  const userId = `insured-${id}`;
  const oldNumber = `OLD-${sequence}`;
  const newNumber = `NEW-${sequence}`;
  await seed(`users/${userId}`, {
    uid: userId,
    firstName: 'Canonical',
    lastName: 'Insured',
    fullName: 'Canonical Insured',
    email: `${userId}@example.test`,
    phone: '555-0100',
    insuranceNumber: oldNumber,
  });
  await seed(`users/${userId}/profile/insurance`, {
    id: `insurance_${userId}`,
    userId,
    insuranceNumber: oldNumber,
    contractNumber: oldNumber,
    companyName: 'Axiora Assurance',
    createdAt: '2026-10-08T09:00:00.000Z',
    updatedAt: '2026-10-08T09:00:00.000Z',
  });
  if (oldMappingUid !== null) {
    await seed(`insurance_users/${oldNumber}`, {
      uid: oldMappingUid ?? userId,
      status: 'active',
      createdAt: '2026-10-08T09:00:00.000Z',
    });
  }
  if (newMappingUid) {
    await seed(`insurance_users/${newNumber}`, {
      uid: newMappingUid,
      status: 'active',
      createdAt: '2026-10-08T09:00:00.000Z',
    });
  }
  await seed(`insurance_change_requests/${id}`, {
    id,
    userId,
    userEmail: `${userId}@example.test`,
    userFullName: 'Canonical Insured',
    oldInsuranceNumber: oldNumber,
    requestedInsuranceNumber: newNumber,
    status,
    reason: 'Changement de contrat',
    createdAt: `2026-10-08T10:${String(sequence).padStart(2, '0')}:00.000Z`,
    reviewedAt: status === 'pending' ? null : '2026-10-08T11:00:00.000Z',
    reviewedBy: status === 'pending' ? null : 'prior-admin',
    adminComment: status === 'rejected' ? 'Prior rejection' : null,
  });
  return { id, userId, oldNumber, newNumber };
}

await reset();
const admin = client('step5-admin');
const secondAdmin = client('step5-admin-two');
const normal = client('step5-normal');
const anonymous = client('step5-anonymous');
const adminUser = await identity(admin, 'admin.step5@example.test', 'admin');
await identity(secondAdmin, 'admin.two.step5@example.test', 'admin');
await identity(normal, 'user.step5@example.test', 'user');

const approveFixture = await insuranceRequest('insurance-approve');
const approveResult = (
  await admin.approve({ requestId: approveFixture.id, adminComment: '  Vérifié  ' })
).data;
assert.deepEqual(approveResult, { success: true, idempotent: false });
const approvedRequest = (
  await getDoc(doc(admin.firestore, 'insurance_change_requests', approveFixture.id))
).data();
assert.equal(approvedRequest.status, 'approved');
assert.equal(approvedRequest.reviewedBy, adminUser.uid);
assert.equal(approvedRequest.adminComment, 'Vérifié');
assert.equal(
  (await getDoc(doc(admin.firestore, 'users', approveFixture.userId))).data().insuranceNumber,
  approveFixture.newNumber,
);
console.log('PASS admin approval atomically updates canonical insurance ownership');

const rejectFixture = await insuranceRequest('insurance-reject');
const rejectResult = (
  await admin.reject({ requestId: rejectFixture.id, adminComment: '  Pièce invalide  ' })
).data;
assert.deepEqual(rejectResult, { success: true, idempotent: false });
const rejectedRequest = (
  await getDoc(doc(admin.firestore, 'insurance_change_requests', rejectFixture.id))
).data();
assert.equal(rejectedRequest.status, 'rejected');
assert.equal(rejectedRequest.adminComment, 'Pièce invalide');
assert.equal(
  (await getDoc(doc(admin.firestore, 'users', rejectFixture.userId))).data().insuranceNumber,
  rejectFixture.oldNumber,
);
console.log('PASS admin rejection changes review state without changing insurance ownership');

const authorization = await insuranceRequest('insurance-authorization');
await expectCode(normal.approve({ requestId: authorization.id }), 'permission-denied');
await expectCode(
  normal.reject({ requestId: authorization.id, adminComment: 'Forbidden' }),
  'permission-denied',
);
await expectCode(anonymous.approve({ requestId: authorization.id }), 'unauthenticated');
await expectCode(
  anonymous.reject({ requestId: authorization.id, adminComment: 'Anonymous' }),
  'unauthenticated',
);
console.log('PASS normal and unauthenticated callers are denied for both actions');

await expectCode(admin.approve(null), 'invalid-argument');
await expectCode(admin.approve({}), 'invalid-argument');
await expectCode(admin.approve({ requestId: '   ' }), 'invalid-argument');
await expectCode(admin.reject({ requestId: authorization.id }), 'invalid-argument');
await expectCode(
  admin.reject({ requestId: authorization.id, adminComment: '   ' }),
  'invalid-argument',
);
console.log('PASS malformed payloads, invalid IDs, and missing rejection comments are rejected');

await expectCode(admin.approve({ requestId: 'insurance-unknown' }), 'not-found');
console.log('PASS unknown request is rejected safely');

await expectCode(admin.approve({ requestId: approveFixture.id }), 'failed-precondition');
await expectCode(
  admin.reject({ requestId: approveFixture.id, adminComment: 'Too late' }),
  'failed-precondition',
);
await expectCode(
  admin.reject({ requestId: rejectFixture.id, adminComment: 'Replay' }),
  'failed-precondition',
);
console.log('PASS already-approved and already-rejected requests reject every replay');

const longFixture = await insuranceRequest('insurance-long-comment');
const longComment = 'R'.repeat(10_000);
assert.equal(
  (await admin.reject({ requestId: longFixture.id, adminComment: longComment })).data.success,
  true,
);
console.log('PASS canonical backend accepts long non-empty comments (no maximum is defined)');

const staleFixture = await insuranceRequest('insurance-stale', { newMappingUid: 'victim-user' });
await expectCode(admin.approve({ requestId: staleFixture.id }), 'already-exists');
assert.equal(
  (await getDoc(doc(admin.firestore, 'insurance_change_requests', staleFixture.id))).data().status,
  'pending',
);
console.log('PASS stale ownership conflict fails atomically and remains pending');

const raceFixture = await insuranceRequest('insurance-race');
const race = await Promise.allSettled([
  admin.approve({ requestId: raceFixture.id }),
  secondAdmin.reject({ requestId: raceFixture.id, adminComment: 'Concurrent rejection' }),
]);
assert.equal(race.filter((result) => result.status === 'fulfilled').length, 1);
assert.equal(
  race.filter(
    (result) =>
      result.status === 'rejected' && result.reason?.code === 'functions/failed-precondition',
  ).length,
  1,
);
console.log('PASS concurrent opposing reviews produce one winner and one stale failure');

const queue = await getDocs(
  query(
    collection(admin.firestore, 'insurance_change_requests'),
    orderBy('createdAt', 'desc'),
    limit(50),
  ),
);
assert.equal(queue.size, 6);
await assert.rejects(
  getDocs(collection(normal.firestore, 'insurance_change_requests')),
  (error) => error?.code === 'permission-denied',
);
await assert.rejects(
  updateDoc(doc(admin.firestore, 'insurance_change_requests', authorization.id), {
    status: 'approved',
  }),
  (error) => error?.code === 'permission-denied',
);
console.log(
  'PASS admin queue read is allowed while broad reads and direct client writes are denied',
);

await Promise.all([admin, secondAdmin, normal, anonymous].map(({ app }) => deleteApp(app)));
