/**
 * Part 5 local-emulator integration and attack suite.
 *
 * Required emulators: Auth 9099, Functions 5001, Firestore 8085.
 * Required project: demo-axiora-01 (never a production project).
 */

import {after, afterEach, beforeEach, describe, it} from 'node:test';
import assert from 'node:assert/strict';
import {deleteApp, initializeApp} from 'firebase-admin/app';
import {getAuth} from 'firebase-admin/auth';
import {FieldValue, getFirestore, Timestamp} from 'firebase-admin/firestore';

const PROJECT_ID = 'demo-axiora-01';
const AUTH_HOST = process.env.FIREBASE_AUTH_EMULATOR_HOST ?? '127.0.0.1:9099';
const FIRESTORE_HOST = process.env.FIRESTORE_EMULATOR_HOST ?? '127.0.0.1:8085';
const FUNCTIONS_ORIGIN = `http://127.0.0.1:5001/${PROJECT_ID}/us-central1`;
const PASSWORD = 'LocalOnly-123!';

assert.equal(process.env.GCLOUD_PROJECT, PROJECT_ID);
assert.match(AUTH_HOST, /^(127\.0\.0\.1|localhost):9099$/);
assert.match(FIRESTORE_HOST, /^(127\.0\.0\.1|localhost):8085$/);

const app = initializeApp({projectId: PROJECT_ID}, 'part5-e2e');
const auth = getAuth(app);
const db = getFirestore(app);

const delay = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

async function clearEmulators() {
  const firestoreResponse = await fetch(
    `http://${FIRESTORE_HOST}/emulator/v1/projects/${PROJECT_ID}/databases/(default)/documents`,
    {method: 'DELETE'}
  );
  assert.equal(firestoreResponse.ok, true, 'Firestore emulator clear failed');

  const authResponse = await fetch(
    `http://${AUTH_HOST}/emulator/v1/projects/${PROJECT_ID}/accounts`,
    {method: 'DELETE'}
  );
  assert.equal(authResponse.ok, true, 'Auth emulator clear failed');
}

async function identity(uid, {role, seedRoot = false} = {}) {
  const email = `${uid}@example.test`;
  await auth.createUser({uid, email, password: PASSWORD, emailVerified: true});
  const response = await fetch(
    `http://${AUTH_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake`,
    {
      method: 'POST',
      headers: {'content-type': 'application/json'},
      body: JSON.stringify({email, password: PASSWORD, returnSecureToken: true}),
    }
  );
  const body = await response.json();
  assert.equal(response.ok, true, JSON.stringify(body));

  if (seedRoot || role) {
    await db.doc(`users/${uid}`).set({
      uid,
      email,
      fullName: uid,
      phone: '555-0100',
      ...(role ? {role} : {}),
    });
  }
  // Emulator-only synthetic ID-token claim. Auth emulator cannot perform TOTP;
  // production signed tokens and actual TOTP issuance require staging E2E.
  const token = role === 'admin' ? withSyntheticTotpClaim(body.idToken) : body.idToken;
  return {uid, email, token};
}

function withSyntheticTotpClaim(emulatorToken) {
  const [header, encodedPayload] = emulatorToken.split('.');
  const payload = JSON.parse(Buffer.from(encodedPayload, 'base64url').toString('utf8'));
  payload.firebase = {...payload.firebase, sign_in_second_factor: 'totp'};
  return `${header}.${Buffer.from(JSON.stringify(payload)).toString('base64url')}.`;
}

function withoutSyntheticTotpClaim(emulatorToken) {
  const [header, encodedPayload] = emulatorToken.split('.');
  const payload = JSON.parse(Buffer.from(encodedPayload, 'base64url').toString('utf8'));
  delete payload.firebase.sign_in_second_factor;
  return `${header}.${Buffer.from(JSON.stringify(payload)).toString('base64url')}.`;
}

async function callFunction(name, data, token) {
  const response = await fetch(`${FUNCTIONS_ORIGIN}/${name}`, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      ...(token ? {authorization: `Bearer ${token}`} : {}),
    },
    body: JSON.stringify({data}),
  });
  const body = await response.json();
  return {
    ok: !body.error,
    data: body.data ?? body.result,
    error: body.error,
    status: response.status,
  };
}

function assertCallableError(result, expectedStatus) {
  assert.equal(result.ok, false, JSON.stringify(result));
  assert.equal(result.error?.status, expectedStatus, JSON.stringify(result));
}

async function waitFor(read, predicate, label, timeoutMilliseconds = 10000) {
  const deadline = Date.now() + timeoutMilliseconds;
  let latest;
  while (Date.now() < deadline) {
    latest = await read();
    if (predicate(latest)) return latest;
    await delay(75);
  }
  assert.fail(`${label} timed out; latest=${JSON.stringify(latest)}`);
}

function submittedMaster(ownerUid, constatId, targetInsurance = 'TARGET-1', overrides = {}) {
  return {
    id: constatId,
    userId: ownerUid,
    referenceNumber: `REF-${constatId}`,
    status: 'submitted',
    approvalStatus: 'none',
    clientRequestId: `request-${constatId}`,
    partyBTargetInsuranceSnapshot: {insuranceNumber: targetInsurance},
    driverSnapshot: {fullName: 'Untouched participant evidence'},
    photoScanIds: [],
    supportingDocumentScanIds: [],
    isAutoFilled: false,
    createdAt: '2026-08-24T09:00:00.000Z',
    updatedAt: '2026-08-24T09:00:00.000Z',
    ...overrides,
  };
}

function acceptedMaster(ownerUid, constatId, approverUid, overrides = {}) {
  return submittedMaster(ownerUid, constatId, 'TARGET-1', {
    approvalStatus: 'accepted',
    approvalRequestedToUid: approverUid,
    approvalRequestedToInsuranceNumber: 'TARGET-1',
    approvalRequestedAt: '2026-08-24T09:05:00.000Z',
    approvalRespondedAt: '2026-08-24T09:10:00.000Z',
    partyBConfirmedAt: '2026-08-24T09:10:00.000Z',
    partyBConfirmedByUid: approverUid,
    ...overrides,
  });
}

function acceptedMirror(ownerUid, constatId, approverUid, overrides = {}) {
  const master = acceptedMaster(ownerUid, constatId, approverUid);
  return {
    ...master,
    ownerUid,
    approverUid,
    sourceMasterPath: `users/${ownerUid}/constats/${constatId}`,
    mirroredAt: '2026-08-24T09:11:00.000Z',
    backendSchemaVersion: 1,
    ...overrides,
  };
}

async function seedAdmin(uid = 'admin-1') {
  return identity(uid, {role: 'admin', seedRoot: true});
}

async function seedAcceptedPair(ownerUid, constatId, approverUid, overrides = {}) {
  await db.doc(`users/${ownerUid}`).set({uid: ownerUid, email: `${ownerUid}@example.test`});
  await db.doc(`users/${approverUid}`).set({uid: approverUid, email: `${approverUid}@example.test`});
  await db.doc(`users/${ownerUid}/constats/${constatId}`).set(
    acceptedMaster(ownerUid, constatId, approverUid, overrides.master)
  );
  await db.doc(`approved_constats/${constatId}`).set(
    acceptedMirror(ownerUid, constatId, approverUid, overrides.mirror)
  );
}

async function seedInsuranceRequest({
  requestId = 'change-1',
  userId = 'insured-1',
  oldNumber = 'OLD-1',
  newNumber = 'NEW-1',
  oldMappingUid = userId,
  newMappingUid,
} = {}) {
  await db.doc(`users/${userId}`).set({
    uid: userId,
    email: `${userId}@example.test`,
    fullName: 'Authoritative User',
    phone: '555-0199',
    insuranceNumber: oldNumber,
  });
  await db.doc(`users/${userId}/profile/insurance`).set({
    id: `insurance_${userId}`,
    userId,
    insuranceNumber: oldNumber,
    contractNumber: oldNumber,
    companyName: 'Axiora Assurance',
    createdAt: '2026-08-20T00:00:00.000Z',
    updatedAt: '2026-08-20T00:00:00.000Z',
  });
  if (oldMappingUid !== null) {
    await db.doc(`insurance_users/${oldNumber}`).set({
      uid: oldMappingUid,
      status: 'active',
      createdAt: '2026-08-20T00:00:00.000Z',
    });
  }
  if (newMappingUid) {
    await db.doc(`insurance_users/${newNumber}`).set({
      uid: newMappingUid,
      status: 'active',
      createdAt: '2026-08-20T00:00:00.000Z',
    });
  }
  await db.doc(`insurance_change_requests/${requestId}`).set({
    id: requestId,
    userId,
    userEmail: 'forged-request-email@example.test',
    userFullName: 'Forged Request Name',
    oldInsuranceNumber: oldNumber,
    requestedInsuranceNumber: newNumber,
    status: 'pending',
    reason: 'Legitimate request',
    createdAt: FieldValue.serverTimestamp(),
    reviewedAt: null,
    reviewedBy: null,
    adminComment: null,
  });
  return {requestId, userId, oldNumber, newNumber};
}

beforeEach(clearEmulators);
afterEach(() => delay(250));
after(() => deleteApp(app));

describe('registerUser callable E2E', () => {
  it('registers valid data with trim/uppercase normalization and trusted Auth identity', async () => {
    const user = await identity('registration-valid');
    const result = await callFunction('registerUser', {
      firstName: ' Ada ', lastName: ' Lovelace ', phone: ' 555-0101 ',
      insuranceNumber: '  tn-ins-001  ', uid: 'forged-uid', role: 'admin',
    }, user.token);
    assert.equal(result.ok, true, JSON.stringify(result));
    assert.equal(result.data.idempotent, false);

    const root = (await db.doc(`users/${user.uid}`).get()).data();
    const mapping = (await db.doc('insurance_users/TN-INS-001').get()).data();
    assert.deepEqual(root, {
      uid: user.uid,
      firstName: 'Ada',
      lastName: 'Lovelace',
      fullName: 'Ada Lovelace',
      phone: '555-0101',
      insuranceNumber: 'TN-INS-001',
      createdAt: root.createdAt,
      email: user.email,
    });
    assert.equal(root.role, undefined);
    assert.equal(mapping.uid, user.uid);
    assert.equal(mapping.status, 'active');
  }, {timeout: 20000});

  it('returns idempotent success for a same-user replay', async () => {
    const user = await identity('registration-replay');
    const payload = {firstName: 'Same', lastName: 'User', phone: '1', insuranceNumber: 'REPLAY-1'};
    assert.equal((await callFunction('registerUser', payload, user.token)).ok, true);
    const replay = await callFunction('registerUser', payload, user.token);
    assert.equal(replay.ok, true);
    assert.equal(replay.data.idempotent, true);
    assert.equal((await db.collection('insurance_users').get()).size, 1);
  });

  it('denies a duplicate number owned by another user without creating loser state', async () => {
    const owner = await identity('registration-owner');
    const loser = await identity('registration-loser');
    const payload = {firstName: 'One', lastName: 'User', phone: '1', insuranceNumber: 'DUP-1'};
    assert.equal((await callFunction('registerUser', payload, owner.token)).ok, true);
    const duplicate = await callFunction('registerUser', payload, loser.token);
    assertCallableError(duplicate, 'ALREADY_EXISTS');
    assert.equal((await db.doc(`users/${loser.uid}`).get()).exists, false);
    assert.equal((await db.doc('insurance_users/DUP-1').get()).data().uid, owner.uid);
  });

  it('denies unauthenticated registration', async () => {
    const result = await callFunction('registerUser', {
      firstName: 'No', lastName: 'Auth', phone: '1', insuranceNumber: 'NOAUTH-1',
    });
    assertCallableError(result, 'UNAUTHENTICATED');
  });

  it('ignores forged uid and role fields', async () => {
    const user = await identity('registration-forged');
    const result = await callFunction('registerUser', {
      firstName: 'Real', lastName: 'Actor', phone: '1', insuranceNumber: 'FORGED-1',
      uid: 'victim', role: 'admin',
    }, user.token);
    assert.equal(result.ok, true);
    assert.equal((await db.doc('users/victim').get()).exists, false);
    const root = (await db.doc(`users/${user.uid}`).get()).data();
    assert.equal(root.uid, user.uid);
    assert.equal(root.role, undefined);
  });

  it('fails closed for both mapping-only and user-only partial state', async () => {
    const mappingOnly = await identity('registration-partial-map');
    await db.doc('insurance_users/PARTIAL-MAP').set({uid: mappingOnly.uid});
    assertCallableError(await callFunction('registerUser', {
      firstName: 'Map', lastName: 'Only', phone: '1', insuranceNumber: 'PARTIAL-MAP',
    }, mappingOnly.token), 'FAILED_PRECONDITION');

    const userOnly = await identity('registration-partial-user');
    await db.doc(`users/${userOnly.uid}`).set({uid: userOnly.uid, insuranceNumber: 'PARTIAL-USER'});
    assertCallableError(await callFunction('registerUser', {
      firstName: 'User', lastName: 'Only', phone: '1', insuranceNumber: 'PARTIAL-USER',
    }, userOnly.token), 'FAILED_PRECONDITION');
  });

  it('allows exactly one winner for concurrent duplicate claims', async () => {
    const first = await identity('registration-race-a');
    const second = await identity('registration-race-b');
    const payload = {firstName: 'Race', lastName: 'User', phone: '1', insuranceNumber: 'RACE-1'};
    const results = await Promise.all([
      callFunction('registerUser', payload, first.token),
      callFunction('registerUser', payload, second.token),
    ]);
    assert.equal(results.filter((result) => result.ok).length, 1);
    assert.equal(results.filter((result) => result.error?.status === 'ALREADY_EXISTS').length, 1);
    const mapping = (await db.doc('insurance_users/RACE-1').get()).data();
    assert.ok([first.uid, second.uid].includes(mapping.uid));
    const roots = await Promise.all([
      db.doc(`users/${first.uid}`).get(), db.doc(`users/${second.uid}`).get(),
    ]);
    assert.equal(roots.filter((snapshot) => snapshot.exists).length, 1);
  });
});

describe('onConstatSubmitted trigger E2E', () => {
  async function seedHandoffActors(targetUid = 'party-b', insurance = 'TARGET-1') {
    await db.doc('users/owner').set({uid: 'owner'});
    await db.doc(`users/${targetUid}`).set({uid: targetUid});
    await db.doc(`insurance_users/${insurance}`).set({uid: targetUid, status: 'active'});
  }

  it('handles direct submitted creation atomically and uses only Party B target insurance', async () => {
    await seedHandoffActors();
    await db.doc('users/owner/constats/handoff-create').set(submittedMaster(
      'owner', 'handoff-create', ' target-1 ',
      {insuranceSnapshot: {insuranceNumber: 'WRONG-GENERIC'}}
    ));
    const master = await waitFor(
      async () => (await db.doc('users/owner/constats/handoff-create').get()).data(),
      (data) => data?.approvalStatus === 'pending',
      'direct submitted handoff'
    );
    assert.equal(master.approvalRequestedToUid, 'party-b');
    assert.equal(master.approvalRequestedToInsuranceNumber, 'TARGET-1');
    const notification = (await db.doc('users/party-b/notifications/notif_handoff-create').get()).data();
    assert.equal(notification.userId, 'party-b');
    assert.equal(notification.ownerUid, 'owner');
    assert.equal(new Date(notification.createdAt).toISOString(), notification.createdAt);
  });

  it('handles draft to submitted transition', async () => {
    await seedHandoffActors();
    const ref = db.doc('users/owner/constats/handoff-update');
    await ref.set(submittedMaster('owner', 'handoff-update', 'TARGET-1', {
      status: 'draft', approvalStatus: 'none',
    }));
    await ref.update({status: 'submitted', updatedAt: '2026-08-24T09:01:00.000Z'});
    await waitFor(async () => (await ref.get()).data(), (data) => data?.approvalStatus === 'pending', 'updated handoff');
    assert.equal((await db.doc('users/party-b/notifications/notif_handoff-update').get()).exists, true);
  });

  it('leaves submission valid and unassigned when mapping is missing', async () => {
    await db.doc('users/owner').set({uid: 'owner'});
    const ref = db.doc('users/owner/constats/handoff-missing');
    await ref.set(submittedMaster('owner', 'handoff-missing', 'MISSING-1'));
    await delay(1000);
    const master = (await ref.get()).data();
    assert.equal(master.status, 'submitted');
    assert.equal(master.approvalStatus, 'none');
    assert.equal(master.approvalRequestedToUid, undefined);
    assert.equal((await db.collection('users').doc('owner').collection('notifications').get()).empty, true);
  });

  it('blocks self mapping and a mapping whose target user does not exist', async () => {
    await db.doc('users/owner').set({uid: 'owner'});
    await db.doc('insurance_users/SELF-1').set({uid: 'owner', status: 'active'});
    await db.doc('insurance_users/GHOST-1').set({uid: 'ghost', status: 'active'});
    await db.doc('users/owner/constats/handoff-self').set(submittedMaster('owner', 'handoff-self', 'SELF-1'));
    await db.doc('users/owner/constats/handoff-ghost').set(submittedMaster('owner', 'handoff-ghost', 'GHOST-1'));
    await delay(1000);
    for (const id of ['handoff-self', 'handoff-ghost']) {
      assert.equal((await db.doc(`users/owner/constats/${id}`).get()).data().approvalStatus, 'none');
    }
  });

  it('ignores invalid identity, forged target UID, and every already-started workflow state', async () => {
    await seedHandoffActors();
    const cases = [
      ['bad-id', {id: 'other'}],
      ['bad-user', {userId: 'other'}],
      ['forged-target', {approvalRequestedToUid: 'attacker'}],
      ['pending', {approvalStatus: 'pending'}],
      ['accepted', {approvalStatus: 'accepted'}],
      ['rejected', {approvalStatus: 'rejected'}],
      ['correction', {approvalStatus: 'correction'}],
      ['correction-alias', {approvalStatus: 'correction_requested'}],
    ];
    for (const [id, patch] of cases) {
      await db.doc(`users/owner/constats/${id}`).set(submittedMaster('owner', id, 'TARGET-1', patch));
    }
    await delay(1200);
    for (const [id, patch] of cases) {
      const data = (await db.doc(`users/owner/constats/${id}`).get()).data();
      assert.equal(data.approvalStatus, patch.approvalStatus ?? 'none');
    }
    assert.equal((await db.collection('users/party-b/notifications').get()).empty, true);
  });

  it('is replay-safe and creates no duplicate notification or reassignment', async () => {
    await seedHandoffActors();
    const ref = db.doc('users/owner/constats/handoff-replay');
    await ref.set(submittedMaster('owner', 'handoff-replay'));
    await waitFor(async () => (await ref.get()).data(), (data) => data?.approvalStatus === 'pending', 'initial handoff');
    const notificationRef = db.doc('users/party-b/notifications/notif_handoff-replay');
    const first = (await notificationRef.get()).data();
    await ref.update({notes: 'replay write'});
    await delay(700);
    const second = (await notificationRef.get()).data();
    assert.deepEqual(second, first);
    assert.equal((await db.collection('users/party-b/notifications').get()).size, 1);
  });
});

describe('onConstatAccepted trigger E2E', () => {
  async function transitionToAccepted(constatId, overrides = {}) {
    await db.doc('users/owner').set({uid: 'owner'});
    await db.doc('users/party-b').set({uid: 'party-b'});
    const ref = db.doc(`users/owner/constats/${constatId}`);
    await ref.set(submittedMaster('owner', constatId, 'TARGET-1', {
      approvalStatus: 'pending', approvalRequestedToUid: 'party-b',
      approvalRequestedToInsuranceNumber: 'TARGET-1',
    }));
    await ref.update({
      approvalStatus: 'accepted', approvalResponse: 'accepted',
      partyBConfirmedAt: '2026-08-24T09:10:00.000Z',
      partyBConfirmedByUid: 'party-b',
      ...overrides,
    });
    return ref;
  }

  it('creates a compatible trusted mirror for a valid accepted transition', async () => {
    await transitionToAccepted('mirror-valid');
    const mirror = await waitFor(
      async () => {
        const snapshot = await db.doc('approved_constats/mirror-valid').get();
        return snapshot.exists ? snapshot.data() : undefined;
      },
      Boolean,
      'accepted mirror'
    );
    assert.equal(mirror.ownerUid, 'owner');
    assert.equal(mirror.approverUid, 'party-b');
    assert.equal(mirror.sourceMasterPath, 'users/owner/constats/mirror-valid');
    assert.equal(mirror.backendSchemaVersion, 1);
    assert.equal(mirror.driverSnapshot.fullName, 'Untouched participant evidence');
  });

  it('treats a matching pre-existing mirror as a safe replay', async () => {
    await db.doc('approved_constats/mirror-replay').set(
      acceptedMirror('owner', 'mirror-replay', 'party-b', {sentinel: 'preserved'})
    );
    await transitionToAccepted('mirror-replay');
    await delay(800);
    assert.equal((await db.doc('approved_constats/mirror-replay').get()).data().sentinel, 'preserved');
  });

  it('does not overwrite a conflicting mirror', async () => {
    await db.doc('approved_constats/mirror-conflict').set(
      acceptedMirror('attacker', 'mirror-conflict', 'party-b', {sentinel: 'conflict'})
    );
    await transitionToAccepted('mirror-conflict');
    await delay(800);
    const mirror = (await db.doc('approved_constats/mirror-conflict').get()).data();
    assert.equal(mirror.ownerUid, 'attacker');
    assert.equal(mirror.sentinel, 'conflict');
  });

  it('rejects wrong Party B confirmation actor and invalid master identity', async () => {
    await transitionToAccepted('mirror-wrong-actor', {partyBConfirmedByUid: 'attacker'});
    await transitionToAccepted('mirror-wrong-id', {id: 'other'});
    await delay(1000);
    assert.equal((await db.doc('approved_constats/mirror-wrong-actor').get()).exists, false);
    assert.equal((await db.doc('approved_constats/mirror-wrong-id').get()).exists, false);
  });
});

describe('adminDecision callable E2E', () => {
  it('approves atomically, preserves evidence, and creates exact owner/Party B notifications', async () => {
    const admin = await seedAdmin();
    await seedAcceptedPair('owner', 'admin-approve', 'party-b');
    const result = await callFunction('adminDecision', {
      constatId: 'admin-approve', decision: 'approved', ownerUid: 'attacker', adminUid: 'attacker',
    }, admin.token);
    assert.equal(result.ok, true, JSON.stringify(result));

    const master = (await db.doc('users/owner/constats/admin-approve').get()).data();
    const mirror = (await db.doc('approved_constats/admin-approve').get()).data();
    assert.equal(master.adminReviewStatus, 'approved');
    assert.equal(mirror.adminReviewedByUid, admin.uid);
    assert.deepEqual(master.driverSnapshot, {fullName: 'Untouched participant evidence'});
    for (const uid of ['owner', 'party-b']) {
      const notification = (await db.doc(`users/${uid}/notifications/notif_admin_approved_admin-approve`).get()).data();
      assert.equal(notification.userId, uid);
      assert.equal(notification.constatId, 'admin-approve');
      assert.equal(notification.ownerUid, 'owner');
    }
  });

  it('rejects with required comment and trusted notifications', async () => {
    const admin = await seedAdmin();
    await seedAcceptedPair('owner', 'admin-reject', 'party-b');
    const result = await callFunction('adminDecision', {
      constatId: 'admin-reject', decision: 'rejected', comment: ' Evidence incomplete ',
    }, admin.token);
    assert.equal(result.ok, true);
    const master = (await db.doc('users/owner/constats/admin-reject').get()).data();
    assert.equal(master.adminReviewStatus, 'rejected');
    assert.equal(master.adminReviewComment, 'Evidence incomplete');
    assert.equal((await db.doc('users/owner/notifications/notif_admin_rejected_admin-reject').get()).exists, true);
  });

  it('denies unauthenticated, normal-user, and forged-role callers', async () => {
    await seedAcceptedPair('owner', 'admin-authz', 'party-b');
    assertCallableError(await callFunction('adminDecision', {
      constatId: 'admin-authz', decision: 'approved',
    }), 'UNAUTHENTICATED');

    const normal = await identity('normal-reviewer', {role: 'user', seedRoot: true});
    assertCallableError(await callFunction('adminDecision', {
      constatId: 'admin-authz', decision: 'approved', role: 'admin',
    }, normal.token), 'PERMISSION_DENIED');

    const admin = await seedAdmin();
    assertCallableError(await callFunction('adminDecision', {
      constatId: 'admin-authz', decision: 'approved', mfa: 'totp',
    }, withoutSyntheticTotpClaim(admin.token)), 'PERMISSION_DENIED');
    assertCallableError(await callFunction('adminDecision', {
      constatId: 'admin-authz', decision: 'approved',
    }, withSyntheticTotpClaim(normal.token)), 'PERMISSION_DENIED');
  });

  it('fails closed for missing mirror/master, state mismatch, owner mismatch, and wrong Party B actor', async () => {
    const admin = await seedAdmin();
    assertCallableError(await callFunction('adminDecision', {
      constatId: 'missing', decision: 'approved',
    }, admin.token), 'NOT_FOUND');

    await db.doc('approved_constats/missing-master').set(acceptedMirror('owner', 'missing-master', 'party-b'));
    assertCallableError(await callFunction('adminDecision', {
      constatId: 'missing-master', decision: 'approved',
    }, admin.token), 'NOT_FOUND');

    await seedAcceptedPair('owner', 'state-mismatch', 'party-b', {
      master: {approvalStatus: 'pending'}, mirror: {approvalStatus: 'accepted'},
    });
    assertCallableError(await callFunction('adminDecision', {
      constatId: 'state-mismatch', decision: 'approved',
    }, admin.token), 'FAILED_PRECONDITION');

    await seedAcceptedPair('owner', 'owner-mismatch', 'party-b', {
      mirror: {ownerUid: 'attacker'},
    });
    assertCallableError(await callFunction('adminDecision', {
      constatId: 'owner-mismatch', decision: 'approved',
    }, admin.token), 'NOT_FOUND');

    await seedAcceptedPair('owner', 'actor-mismatch', 'party-b', {
      master: {partyBConfirmedByUid: 'attacker'},
      mirror: {partyBConfirmedByUid: 'attacker'},
    });
    assertCallableError(await callFunction('adminDecision', {
      constatId: 'actor-mismatch', decision: 'approved',
    }, admin.token), 'FAILED_PRECONDITION');
  });

  it('returns idempotent success for the same decision and rejects a conflicting second decision', async () => {
    const admin = await seedAdmin();
    await seedAcceptedPair('owner', 'admin-replay', 'party-b');
    assert.equal((await callFunction('adminDecision', {
      constatId: 'admin-replay', decision: 'approved',
    }, admin.token)).ok, true);
    const replay = await callFunction('adminDecision', {
      constatId: 'admin-replay', decision: 'approved',
    }, admin.token);
    assert.equal(replay.ok, true);
    assert.equal(replay.data.idempotent, true);
    assertCallableError(await callFunction('adminDecision', {
      constatId: 'admin-replay', decision: 'rejected', comment: 'Conflict',
    }, admin.token), 'ABORTED');
  });

  it('serializes two concurrent conflicting Admin decisions to exactly one winner', async () => {
    const firstAdmin = await seedAdmin('admin-race-a');
    const secondAdmin = await seedAdmin('admin-race-b');
    await seedAcceptedPair('owner', 'admin-race', 'party-b');
    const results = await Promise.all([
      callFunction('adminDecision', {constatId: 'admin-race', decision: 'approved'}, firstAdmin.token),
      callFunction('adminDecision', {
        constatId: 'admin-race', decision: 'rejected', comment: 'Concurrent rejection',
      }, secondAdmin.token),
    ]);
    assert.equal(results.filter((result) => result.ok).length, 1);
    assert.equal(results.filter((result) => result.error?.status === 'ABORTED').length, 1);
    const master = (await db.doc('users/owner/constats/admin-race').get()).data();
    const mirror = (await db.doc('approved_constats/admin-race').get()).data();
    assert.equal(master.adminReviewStatus, mirror.adminReviewStatus);
    const notifications = await db.collection('users/owner/notifications').get();
    assert.equal(notifications.size, 1);
  });
});

describe('insurance-change callables E2E', () => {
  it('approves atomically using authoritative request/user data and updates both profile number fields', async () => {
    const admin = await seedAdmin();
    const seeded = await seedInsuranceRequest();
    const result = await callFunction('approveInsuranceChange', {
      requestId: seeded.requestId, userId: 'attacker', requestedInsuranceNumber: 'STOLEN', role: 'admin',
    }, admin.token);
    assert.equal(result.ok, true, JSON.stringify(result));

    const request = (await db.doc(`insurance_change_requests/${seeded.requestId}`).get()).data();
    const root = (await db.doc(`users/${seeded.userId}`).get()).data();
    const profile = (await db.doc(`users/${seeded.userId}/profile/insurance`).get()).data();
    const oldMapping = (await db.doc(`insurance_users/${seeded.oldNumber}`).get()).data();
    const newMapping = (await db.doc(`insurance_users/${seeded.newNumber}`).get()).data();
    assert.equal(request.status, 'approved');
    assert.ok(request.reviewedAt instanceof Timestamp);
    assert.equal(request.reviewedBy, admin.uid);
    assert.equal(root.insuranceNumber, seeded.newNumber);
    assert.equal(profile.insuranceNumber, seeded.newNumber);
    assert.equal(profile.contractNumber, seeded.newNumber);
    assert.equal(oldMapping.status, 'changed');
    assert.equal(oldMapping.replacedBy, seeded.newNumber);
    assert.equal(newMapping.uid, seeded.userId);
    assert.equal(newMapping.fullName, 'Authoritative User');
    assert.equal(newMapping.email, `${seeded.userId}@example.test`);
    assert.equal((await db.doc(`users/${seeded.userId}/notifications/notif_insurance_approved_${seeded.requestId}`).get()).exists, true);
  });

  it('rejects by changing only review state and creating the trusted notification', async () => {
    const admin = await seedAdmin();
    const seeded = await seedInsuranceRequest({requestId: 'change-reject'});
    const beforeRoot = (await db.doc(`users/${seeded.userId}`).get()).data();
    const beforeProfile = (await db.doc(`users/${seeded.userId}/profile/insurance`).get()).data();
    const beforeOld = (await db.doc(`insurance_users/${seeded.oldNumber}`).get()).data();
    const result = await callFunction('rejectInsuranceChange', {
      requestId: seeded.requestId, adminComment: ' Invalid evidence ', userId: 'attacker',
    }, admin.token);
    assert.equal(result.ok, true);

    const request = (await db.doc(`insurance_change_requests/${seeded.requestId}`).get()).data();
    assert.equal(request.status, 'rejected');
    assert.equal(request.adminComment, 'Invalid evidence');
    assert.deepEqual((await db.doc(`users/${seeded.userId}`).get()).data(), beforeRoot);
    assert.deepEqual((await db.doc(`users/${seeded.userId}/profile/insurance`).get()).data(), beforeProfile);
    assert.deepEqual((await db.doc(`insurance_users/${seeded.oldNumber}`).get()).data(), beforeOld);
    assert.equal((await db.doc(`insurance_users/${seeded.newNumber}`).get()).exists, false);
    assert.equal((await db.doc(`users/${seeded.userId}/notifications/notif_insurance_rejected_${seeded.requestId}`).get()).exists, true);
  });

  it('denies unauthenticated, non-admin, and forged-role approval/rejection', async () => {
    const seeded = await seedInsuranceRequest({requestId: 'change-authz'});
    assertCallableError(await callFunction('approveInsuranceChange', {
      requestId: seeded.requestId,
    }), 'UNAUTHENTICATED');
    const normal = await identity('normal-insurance-reviewer', {role: 'user', seedRoot: true});
    assertCallableError(await callFunction('approveInsuranceChange', {
      requestId: seeded.requestId, role: 'admin',
    }, normal.token), 'PERMISSION_DENIED');
    assertCallableError(await callFunction('rejectInsuranceChange', {
      requestId: seeded.requestId, adminComment: 'Forged', role: 'admin',
    }, normal.token), 'PERMISSION_DENIED');
    const admin = await seedAdmin();
    for (const name of ['approveInsuranceChange', 'rejectInsuranceChange']) {
      assertCallableError(await callFunction(name, {
        requestId: seeded.requestId, adminComment: 'Password only', mfa: 'totp',
      }, withoutSyntheticTotpClaim(admin.token)), 'PERMISSION_DENIED');
    }
  });

  it('rejects request replay and cross-decision stale review attempts', async () => {
    const admin = await seedAdmin();
    const approved = await seedInsuranceRequest({requestId: 'change-approved'});
    assert.equal((await callFunction('approveInsuranceChange', {requestId: approved.requestId}, admin.token)).ok, true);
    assertCallableError(await callFunction('approveInsuranceChange', {
      requestId: approved.requestId,
    }, admin.token), 'FAILED_PRECONDITION');
    assertCallableError(await callFunction('rejectInsuranceChange', {
      requestId: approved.requestId, adminComment: 'Too late',
    }, admin.token), 'FAILED_PRECONDITION');

    const rejected = await seedInsuranceRequest({
      requestId: 'change-rejected', userId: 'insured-2', oldNumber: 'OLD-2', newNumber: 'NEW-2',
    });
    assert.equal((await callFunction('rejectInsuranceChange', {
      requestId: rejected.requestId, adminComment: 'Rejected once',
    }, admin.token)).ok, true);
    assertCallableError(await callFunction('approveInsuranceChange', {
      requestId: rejected.requestId,
    }, admin.token), 'FAILED_PRECONDITION');
  });

  it('blocks new mapping theft and old mapping ownership mismatch with zero partial writes', async () => {
    const admin = await seedAdmin();
    const newConflict = await seedInsuranceRequest({
      requestId: 'change-new-conflict', newMappingUid: 'victim',
    });
    assertCallableError(await callFunction('approveInsuranceChange', {
      requestId: newConflict.requestId,
    }, admin.token), 'ALREADY_EXISTS');
    assert.equal((await db.doc(`insurance_change_requests/${newConflict.requestId}`).get()).data().status, 'pending');
    assert.equal((await db.doc(`users/${newConflict.userId}`).get()).data().insuranceNumber, newConflict.oldNumber);
    assert.equal((await db.doc(`insurance_users/${newConflict.newNumber}`).get()).data().uid, 'victim');

    const oldConflict = await seedInsuranceRequest({
      requestId: 'change-old-conflict', userId: 'insured-2',
      oldNumber: 'OLD-2', newNumber: 'NEW-2', oldMappingUid: 'victim',
    });
    assertCallableError(await callFunction('approveInsuranceChange', {
      requestId: oldConflict.requestId,
    }, admin.token), 'FAILED_PRECONDITION');
    assert.equal((await db.doc(`insurance_change_requests/${oldConflict.requestId}`).get()).data().status, 'pending');
    assert.equal((await db.doc(`insurance_users/${oldConflict.newNumber}`).get()).exists, false);
  });

  it('allows an absent historical old mapping and same-user existing new mapping', async () => {
    const admin = await seedAdmin();
    const seeded = await seedInsuranceRequest({
      requestId: 'change-same-user-new', oldMappingUid: null, newMappingUid: 'insured-1',
    });
    const result = await callFunction('approveInsuranceChange', {requestId: seeded.requestId}, admin.token);
    assert.equal(result.ok, true, JSON.stringify(result));
    assert.equal((await db.doc(`insurance_users/${seeded.newNumber}`).get()).data().uid, seeded.userId);
  });

  it('serializes concurrent Admin approvals to one success with one atomic notification', async () => {
    const firstAdmin = await seedAdmin('insurance-admin-a');
    const secondAdmin = await seedAdmin('insurance-admin-b');
    const seeded = await seedInsuranceRequest({requestId: 'change-race'});
    const results = await Promise.all([
      callFunction('approveInsuranceChange', {requestId: seeded.requestId}, firstAdmin.token),
      callFunction('approveInsuranceChange', {requestId: seeded.requestId}, secondAdmin.token),
    ]);
    assert.equal(results.filter((result) => result.ok).length, 1);
    assert.equal(results.filter((result) => result.error?.status === 'FAILED_PRECONDITION').length, 1);
    assert.equal((await db.collection(`users/${seeded.userId}/notifications`).get()).size, 1);
    assert.equal((await db.doc(`insurance_change_requests/${seeded.requestId}`).get()).data().status, 'approved');
  });
});
