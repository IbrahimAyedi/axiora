import assert from 'node:assert/strict';
import { deleteApp, initializeApp } from 'firebase/app';
import { connectAuthEmulator, createUserWithEmailAndPassword, getAuth } from 'firebase/auth';
import {
  collection,
  connectFirestoreEmulator,
  documentId,
  getDocs,
  getFirestore,
  limit,
  orderBy,
  query,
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
export async function seedDashboardDocument(path, fields) {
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
  await seedDashboardDocument(`users/${user.uid}`, {
    uid: user.uid,
    role,
    email,
    fullName: role === 'admin' ? 'Dashboard Admin' : 'Dashboard User',
    createdAt: '2026-10-08T08:00:00.000Z',
  });
  return user;
}
function constat(id, status, hour) {
  return {
    id,
    userId: 'owner-dashboard',
    ownerUid: 'owner-dashboard',
    approverUid: 'party-dashboard',
    referenceNumber: `AX-DASH-${id}`,
    status: 'submitted',
    approvalStatus: 'accepted',
    adminReviewStatus: status === 'pending' ? null : status,
    adminReviewedAt: status === 'pending' ? null : `2026-10-08T${hour}:30:00.000Z`,
    sourceMasterPath: `users/owner-dashboard/constats/${id}`,
    mirroredAt: `2026-10-08T${hour}:00:00.000Z`,
  };
}
function insurance(id, status, hour) {
  return {
    id,
    userId: 'dashboard-user',
    userEmail: 'private@example.test',
    userFullName: 'Private Dashboard User',
    oldInsuranceNumber: `PRIVATE-OLD-${id}`,
    requestedInsuranceNumber: `PRIVATE-NEW-${id}`,
    status,
    reason: 'Private reason',
    createdAt: `2026-10-08T${hour}:00:00.000Z`,
    reviewedAt: status === 'pending' ? null : `2026-10-08T${hour}:30:00.000Z`,
    reviewedBy: status === 'pending' ? null : 'admin',
    adminComment: status === 'pending' ? null : 'Private comment',
  };
}

await reset();
const admin = client('step6c-admin');
const normal = client('step6c-normal');
const anonymous = client('step6c-anonymous');
const adminUser = await identity(admin, 'admin.step6c@example.test', 'admin');
const normalUser = await identity(normal, 'user.step6c@example.test', 'user');
export const dashboardAdminUid = adminUser.uid;
export const dashboardNormalUid = normalUser.uid;
await seedDashboardDocument(
  'approved_constats/dashboard-pending',
  constat('dashboard-pending', 'pending', '12'),
);
await seedDashboardDocument(
  'approved_constats/dashboard-approved',
  constat('dashboard-approved', 'approved', '11'),
);
await seedDashboardDocument(
  'approved_constats/dashboard-rejected',
  constat('dashboard-rejected', 'rejected', '10'),
);
await seedDashboardDocument(
  'insurance_change_requests/dashboard-insurance-pending',
  insurance('dashboard-insurance-pending', 'pending', '12'),
);
await seedDashboardDocument(
  'insurance_change_requests/dashboard-insurance-approved',
  insurance('dashboard-insurance-approved', 'approved', '11'),
);
await seedDashboardDocument(
  'insurance_change_requests/dashboard-insurance-rejected',
  insurance('dashboard-insurance-rejected', 'rejected', '10'),
);
for (const [id, read, type, hour] of [
  ['dashboard-notification-new', false, 'constat_request', '13'],
  ['dashboard-notification-unread', false, 'admin_approval', '12'],
  ['dashboard-notification-read', true, 'insurance_change_approved', '11'],
]) {
  await seedDashboardDocument(`users/${adminUser.uid}/notifications/${id}`, {
    id,
    userId: adminUser.uid,
    type,
    title: `Private title ${id}`,
    body: `Private body ${id}`,
    read,
    createdAt: `2026-10-08T${hour}:00:00.000Z`,
  });
}

const [constats, insuranceRequests, userDocs, notifications] = await Promise.all([
  getDocs(
    query(
      collection(admin.firestore, 'approved_constats'),
      orderBy('mirroredAt', 'desc'),
      limit(50),
    ),
  ),
  getDocs(
    query(
      collection(admin.firestore, 'insurance_change_requests'),
      orderBy('createdAt', 'desc'),
      limit(50),
    ),
  ),
  getDocs(query(collection(admin.firestore, 'users'), orderBy(documentId(), 'asc'), limit(50))),
  getDocs(
    query(
      collection(admin.firestore, 'users', adminUser.uid, 'notifications'),
      orderBy('createdAt', 'desc'),
      limit(50),
    ),
  ),
]);
assert.equal(constats.docs.filter((item) => item.data().adminReviewStatus == null).length, 1);
assert.equal(insuranceRequests.docs.filter((item) => item.data().status === 'pending').length, 1);
assert.equal(userDocs.size, 2);
assert.equal(notifications.docs.filter((item) => item.data().read === false).length, 2);
console.log('PASS bounded canonical dashboard sources produce deterministic card metrics');
assert.deepEqual(
  constats.docs.map((item) => item.data().adminReviewStatus ?? 'pending'),
  ['pending', 'approved', 'rejected'],
);
assert.deepEqual(
  insuranceRequests.docs.map((item) => item.data().status),
  ['pending', 'approved', 'rejected'],
);
console.log('PASS dashboard status distributions and source ordering are canonical');
for (const target of [
  () => getDocs(query(collection(normal.firestore, 'approved_constats'), limit(50))),
  () => getDocs(query(collection(normal.firestore, 'insurance_change_requests'), limit(50))),
  () => getDocs(query(collection(normal.firestore, 'users'), limit(50))),
  () => getDocs(query(collection(anonymous.firestore, 'approved_constats'), limit(50))),
])
  await assert.rejects(target(), (error) => error?.code === 'permission-denied');
console.log('PASS non-admin and unauthenticated callers cannot read admin dashboard sources');
assert.equal(
  (
    await getDocs(
      query(collection(normal.firestore, 'users', normalUser.uid, 'notifications'), limit(50)),
    )
  ).size,
  0,
);
await assert.rejects(
  getDocs(query(collection(normal.firestore, 'users', adminUser.uid, 'notifications'), limit(50))),
  (error) => error?.code === 'permission-denied',
);
console.log('PASS notification metric remains current-recipient isolated');
await Promise.all([admin, normal, anonymous].map(({ app }) => deleteApp(app)));
