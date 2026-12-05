import assert from 'node:assert/strict';
import { deleteApp, initializeApp } from 'firebase/app';
import { connectAuthEmulator, createUserWithEmailAndPassword, getAuth } from 'firebase/auth';
import { connectFirestoreEmulator, doc, getDoc, getFirestore } from 'firebase/firestore';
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
  return { app, auth, firestore, decide: httpsCallable(functions, 'adminDecision') };
}

async function expectCode(action, code) {
  await assert.rejects(
    action,
    (error) => error?.code === `functions/${code}`,
    `expected functions/${code}`,
  );
}

async function identity(target, email, role) {
  const user = (await createUserWithEmailAndPassword(target.auth, email, password)).user;
  await seed(`users/${user.uid}`, { uid: user.uid, role, email });
  return user;
}

async function acceptedPair(id, status = null) {
  const ownerUid = `owner-${id}`,
    approverUid = `party-b-${id}`;
  const base = {
    id,
    userId: ownerUid,
    referenceNumber: `STEP4-${id}`,
    status: 'submitted',
    approvalStatus: 'accepted',
    approvalRequestedToUid: approverUid,
    partyBConfirmedByUid: approverUid,
    createdAt: '2026-10-08T12:00:00.000Z',
    updatedAt: '2026-10-08T12:01:00.000Z',
    ...(status
      ? {
          adminReviewStatus: status,
          adminReviewComment: status === 'rejected' ? 'Existing rejection' : null,
          adminReviewedAt: '2026-10-08T12:02:00.000Z',
          adminReviewedByUid: 'prior-admin',
        }
      : {}),
  };
  await seed(`users/${ownerUid}/constats/${id}`, base);
  await seed(`approved_constats/${id}`, {
    ...base,
    ownerUid,
    approverUid,
    sourceMasterPath: `users/${ownerUid}/constats/${id}`,
    mirroredAt: '2026-10-08T12:01:30.000Z',
    backendSchemaVersion: 1,
  });
  return { ownerUid, approverUid };
}

await reset();
const admin = client('step4-admin'),
  secondAdmin = client('step4-admin-two'),
  normal = client('step4-normal'),
  anonymous = client('step4-anonymous');
const adminUser = await identity(admin, 'admin.step4@example.test', 'admin');
await identity(secondAdmin, 'admin.two.step4@example.test', 'admin');
await identity(normal, 'user.step4@example.test', 'user');

await acceptedPair('approve');
const approved = (await admin.decide({ constatId: 'approve', decision: 'approved' })).data;
assert.deepEqual(approved, { success: true, idempotent: false, decision: 'approved' });
assert.equal(
  (await getDoc(doc(admin.firestore, 'approved_constats', 'approve'))).data().adminReviewedByUid,
  adminUser.uid,
);
console.log('PASS valid admin approves atomically');

await acceptedPair('reject');
const rejected = (
  await admin.decide({
    constatId: 'reject',
    decision: 'rejected',
    comment: '  Documents incomplets  ',
  })
).data;
assert.deepEqual(rejected, { success: true, idempotent: false, decision: 'rejected' });
assert.equal(
  (await getDoc(doc(admin.firestore, 'approved_constats', 'reject'))).data().adminReviewComment,
  'Documents incomplets',
);
console.log('PASS valid admin rejects with a trimmed required comment');

await acceptedPair('authorization');
await expectCode(
  normal.decide({ constatId: 'authorization', decision: 'approved' }),
  'permission-denied',
);
console.log('PASS normal user decision denied');
await expectCode(
  anonymous.decide({ constatId: 'authorization', decision: 'approved' }),
  'unauthenticated',
);
console.log('PASS unauthenticated decision denied');

await expectCode(admin.decide(null), 'invalid-argument');
await expectCode(admin.decide({ decision: 'approved' }), 'invalid-argument');
console.log('PASS malformed decision payload rejected');
await expectCode(
  admin.decide({ constatId: 'authorization', decision: 'pending' }),
  'invalid-argument',
);
console.log('PASS invalid decision value rejected');
await expectCode(admin.decide({ constatId: 'unknown', decision: 'approved' }), 'not-found');
console.log('PASS unknown constat rejected safely');

const replay = (await admin.decide({ constatId: 'approve', decision: 'approved' })).data;
assert.deepEqual(replay, { success: true, idempotent: true, existingDecision: 'approved' });
await expectCode(
  admin.decide({ constatId: 'approve', decision: 'rejected', comment: 'Conflict' }),
  'aborted',
);
console.log('PASS same decision is idempotent and conflicting replay aborts');

await acceptedPair('comment-validation');
await expectCode(
  admin.decide({ constatId: 'comment-validation', decision: 'rejected' }),
  'invalid-argument',
);
await expectCode(
  admin.decide({ constatId: 'comment-validation', decision: 'rejected', comment: '   ' }),
  'invalid-argument',
);
console.log('PASS missing and whitespace-only rejection comments rejected');

await acceptedPair('long-comment');
const longComment = 'R'.repeat(10_000);
assert.equal(
  (await admin.decide({ constatId: 'long-comment', decision: 'rejected', comment: longComment }))
    .data.success,
  true,
);
console.log('PASS canonical backend accepts long non-empty comments (no maximum is defined)');

await acceptedPair('already-approved', 'approved');
await acceptedPair('already-rejected', 'rejected');
assert.equal(
  (await admin.decide({ constatId: 'already-approved', decision: 'approved' })).data.idempotent,
  true,
);
assert.equal(
  (
    await admin.decide({
      constatId: 'already-rejected',
      decision: 'rejected',
      comment: 'Ignored replay comment',
    })
  ).data.idempotent,
  true,
);
console.log('PASS already-reviewed same-decision calls are idempotent');

await acceptedPair('race');
const race = await Promise.allSettled([
  admin.decide({ constatId: 'race', decision: 'approved' }),
  secondAdmin.decide({ constatId: 'race', decision: 'rejected', comment: 'Concurrent rejection' }),
]);
assert.equal(race.filter((result) => result.status === 'fulfilled').length, 1);
assert.equal(
  race.filter(
    (result) => result.status === 'rejected' && result.reason?.code === 'functions/aborted',
  ).length,
  1,
);
const raceMirror = (await getDoc(doc(admin.firestore, 'approved_constats', 'race'))).data();
assert.ok(['approved', 'rejected'].includes(raceMirror.adminReviewStatus));
console.log('PASS concurrent conflicting decisions produce one winner and one aborted caller');

await Promise.all([admin, secondAdmin, normal, anonymous].map(({ app }) => deleteApp(app)));
