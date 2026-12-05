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
  setDoc,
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
    fullName: role === 'admin' ? 'Notification Admin' : 'Notification User',
  });
  return user;
}
function payload(id, userId, type, createdAt, extras = {}) {
  return {
    id,
    userId,
    type,
    title: `Title ${id}`,
    body: `Body ${id}`,
    read: false,
    createdAt,
    ...extras,
  };
}

await reset();
const admin = client('step6b-admin');
const normal = client('step6b-normal');
const anonymous = client('step6b-anonymous');
const adminUser = await identity(admin, 'admin.step6b@example.test', 'admin');
const normalUser = await identity(normal, 'user.step6b@example.test', 'user');
export const notificationAdminUid = adminUser.uid;
await seed(
  `users/${adminUser.uid}/notifications/notif_admin_approved_constat-browser`,
  payload(
    'notif_admin_approved_constat-browser',
    adminUser.uid,
    'admin_approval',
    '2026-10-08T15:00:00.000Z',
    { constatId: 'constat-browser', ownerUid: adminUser.uid },
  ),
);
await seed(
  `users/${adminUser.uid}/notifications/notif_insurance_rejected_request-browser`,
  payload(
    'notif_insurance_rejected_request-browser',
    adminUser.uid,
    'insurance_change_rejected',
    '2026-10-08T14:00:00.000Z',
  ),
);
await seed(`users/${adminUser.uid}/notifications/notification-read`, {
  ...payload('notification-read', adminUser.uid, 'constat_response', '2026-10-08T13:00:00.000Z'),
  read: true,
});
await seed(
  `users/${adminUser.uid}/notifications/notification-unknown`,
  payload(
    'notification-unknown',
    adminUser.uid,
    'unsafe_external_url',
    '2026-10-08T12:00:00.000Z',
    { url: 'javascript:alert(1)' },
  ),
);
await seed(`users/${adminUser.uid}/notifications/notification-malformed`, {
  id: 'wrong-id',
  userId: adminUser.uid,
  type: 42,
  title: 9,
  body: ['private'],
  read: 'false',
  createdAt: 'not-a-date',
});
await seed(
  `users/${normalUser.uid}/notifications/normal-private`,
  payload('normal-private', normalUser.uid, 'constat_request', '2026-10-08T16:00:00.000Z', {
    privateText: 'OTHER-USER-PRIVATE',
  }),
);

const ownQuery = query(
  collection(admin.firestore, 'users', adminUser.uid, 'notifications'),
  orderBy('createdAt', 'desc'),
  limit(50),
);
const own = await getDocs(ownQuery);
const created = own.docs.map((item) => item.data().createdAt);
assert.deepEqual(created, [...created].sort().reverse());
assert.equal(
  own.docs.some((item) => item.id === 'normal-private'),
  false,
);
console.log('PASS admin reads only the current admin notification path newest first');
await assert.rejects(
  getDoc(doc(admin.firestore, 'users', normalUser.uid, 'notifications', 'normal-private')),
  (error) => error?.code === 'permission-denied',
);
await assert.rejects(
  getDoc(doc(normal.firestore, 'users', adminUser.uid, 'notifications', 'notification-read')),
  (error) => error?.code === 'permission-denied',
);
assert.equal(
  (
    await getDoc(doc(normal.firestore, 'users', normalUser.uid, 'notifications', 'normal-private'))
  ).exists(),
  true,
);
await assert.rejects(
  getDocs(
    query(collection(anonymous.firestore, 'users', adminUser.uid, 'notifications'), limit(50)),
  ),
  (error) => error?.code === 'permission-denied',
);
console.log('PASS recipient isolation and unauthenticated denial follow canonical rules');

await updateDoc(
  doc(
    admin.firestore,
    'users',
    adminUser.uid,
    'notifications',
    'notif_admin_approved_constat-browser',
  ),
  { read: true },
);
assert.equal(
  (
    await getDoc(
      doc(
        admin.firestore,
        'users',
        adminUser.uid,
        'notifications',
        'notif_admin_approved_constat-browser',
      ),
    )
  ).data().read,
  true,
);
await assert.rejects(
  updateDoc(doc(admin.firestore, 'users', normalUser.uid, 'notifications', 'normal-private'), {
    read: true,
  }),
  (error) => error?.code === 'permission-denied',
);
await assert.rejects(
  updateDoc(doc(admin.firestore, 'users', adminUser.uid, 'notifications', 'notification-read'), {
    read: false,
  }),
  (error) => error?.code === 'permission-denied',
);
await assert.rejects(
  updateDoc(doc(admin.firestore, 'users', adminUser.uid, 'notifications', 'notification-read'), {
    title: 'Changed',
  }),
  (error) => error?.code === 'permission-denied',
);
await assert.rejects(
  setDoc(
    doc(admin.firestore, 'users', adminUser.uid, 'notifications', 'arbitrary'),
    payload('arbitrary', adminUser.uid, 'info', '2026-10-08T17:00:00.000Z'),
  ),
  (error) => error?.code === 'permission-denied',
);
console.log('PASS read update changes only own read field and arbitrary creation is denied');

for (let index = 0; index < 55; index += 1) {
  const id = `scale-notification-${String(index).padStart(2, '0')}`;
  await seed(
    `users/${adminUser.uid}/notifications/${id}`,
    payload(
      id,
      adminUser.uid,
      'constat_response',
      `2026-09-${String((index % 28) + 1).padStart(2, '0')}T10:00:00.000Z`,
    ),
  );
}
assert.equal((await getDocs(ownQuery)).size, 50);
console.log('PASS notification query is bounded to 50 documents');
await Promise.all([admin, normal, anonymous].map(({ app }) => deleteApp(app)));
