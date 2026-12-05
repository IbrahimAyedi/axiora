import { after, before, beforeEach, test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  Timestamp,
  collection,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  serverTimestamp,
  setDoc,
  updateDoc,
} from 'firebase/firestore';

const PROJECT_ID = 'demo-axiora-01';
const PARTY_A = 'party-a';
const PARTY_B = 'party-b';
const PARTY_B_2 = 'party-b-2';
const OUTSIDER = 'outsider-c';
const ADMIN = 'admin';
const CONSTAT_ID = 'constat-1';
const NOW = '2026-08-20T10:00:00.000Z';
const LATER = '2026-08-20T10:05:00.000Z';

let environment;
let positiveCount = 0;
let negativeCount = 0;

function allow(name, body) {
  positiveCount += 1;
  test(`ALLOW: ${name}`, body);
}

function deny(name, body) {
  negativeCount += 1;
  test(`DENY: ${name}`, body);
}

// Synthetic claim shape mirrors Firebase's reserved ID-token firebase namespace.
// The emulator does not issue real TOTP sessions; live issuance needs staging.
function dbFor(uid, claims = uid === ADMIN ? {firebase: {sign_in_second_factor: 'totp'}} : {}) {
  return environment
    .authenticatedContext(uid, { email: `${uid}@example.test`, ...claims })
    .firestore();
}

function unauthenticatedDb() {
  return environment.unauthenticatedContext().firestore();
}

async function seed(path, data) {
  await environment.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), path), data);
  });
}

async function seedAdmin() {
  await seed(`users/${ADMIN}`, {
    uid: ADMIN,
    role: 'admin',
    email: `${ADMIN}@example.test`,
  });
}

function draftData(overrides = {}) {
  return {
    id: CONSTAT_ID,
    userId: PARTY_A,
    referenceNumber: 'AX-2026-0001',
    status: 'draft',
    notes: 'draft evidence',
    photoScanIds: [],
    supportingDocumentScanIds: [],
    isAutoFilled: false,
    createdAt: NOW,
    updatedAt: NOW,
    approvalStatus: 'none',
    ...overrides,
  };
}

function submittedData(overrides = {}) {
  return {
    ...draftData(),
    status: 'submitted',
    clientRequestId: CONSTAT_ID,
    approvalStatus: 'pending',
    approvalRequestedToUid: PARTY_B,
    approvalRequestedAt: NOW,
    ...overrides,
  };
}

function correctionRequest(overrides = {}) {
  return {
    id: 'request-1',
    requestedByUid: PARTY_B,
    requestedAt: NOW,
    reason: 'Correct the accident description',
    ...overrides,
  };
}

function correctionData(overrides = {}) {
  return submittedData({
    approvalStatus: 'correction',
    correctionReason: 'Correct the accident description',
    partyBCorrectionRequests: [correctionRequest()],
    ...overrides,
  });
}

function notificationData({
  id,
  userId,
  type,
  title,
  body,
  constatId = CONSTAT_ID,
  ownerUid = PARTY_A,
}) {
  return {
    id,
    userId,
    type,
    title,
    body,
    constatId,
    ownerUid,
    read: false,
    createdAt: LATER,
  };
}

function changeRequestData(overrides = {}) {
  return {
    id: 'change-1',
    userId: PARTY_A,
    userEmail: `${PARTY_A}@example.test`,
    userFullName: 'Party A',
    oldInsuranceNumber: 'OLD-1',
    requestedInsuranceNumber: 'NEW-1',
    status: 'pending',
    reason: 'Policy renewed',
    createdAt: Timestamp.fromDate(new Date(NOW)),
    reviewedAt: null,
    reviewedBy: null,
    adminComment: null,
    ...overrides,
  };
}

deny('PART 9: draft preparation cannot add a request ID before submission', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, draftData());
  await assertFails(updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`),
    {clientRequestId: 'request-stable', updatedAt: LATER}));
});

allow('PART 9: owner updates photo IDs while preserving backend snapshot and request identity', async () => {
  const snapshot = [{id: 'photo', evidence: {version: 1}}];
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, draftData({photoScansSnapshot: snapshot}));
  const ref = doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`);
  await assertSucceeds(updateDoc(ref, {photoScanIds: ['photo'], updatedAt: LATER}));
  await assertSucceeds(updateDoc(ref, {status: 'submitted', clientRequestId: 'request-stable'}));
  assert.deepEqual((await getDoc(ref)).data().photoScansSnapshot, snapshot);
});

deny('PART 9: owner cannot forge trusted photo snapshot metadata', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, draftData());
  await assertFails(updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`),
    {photoScansSnapshot: [{id: 'photo', evidence: {version: 1}}], updatedAt: LATER}));
});

before(async () => {
  const rules = await readFile(
    new URL('../../firestore.rules', import.meta.url),
    'utf8',
  );
  environment = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: { host: '127.0.0.1', port: 8085, rules },
  });
});

beforeEach(async () => {
  await environment.clearFirestore();
});

after(async () => {
  await environment.cleanup();
  console.log(`RULE_CASE_COUNTS allow=${positiveCount} deny=${negativeCount}`);
});

allow('ordinary user creates an own non-privileged root profile', async () => {
  await assertSucceeds(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}`), {
      uid: PARTY_A,
      firstName: 'Party',
      lastName: 'A',
      email: `${PARTY_A}@example.test`,
      phone: '1000',
      createdAt: serverTimestamp(),
    }),
  );
});

allow('owner reads own root profile', async () => {
  await seed(`users/${PARTY_A}`, { uid: PARTY_A, firstName: 'Party' });
  await assertSucceeds(getDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}`)));
});

allow('owner updates ordinary mutable root fields', async () => {
  await seed(`users/${PARTY_A}`, {
    uid: PARTY_A,
    email: `${PARTY_A}@example.test`,
    firstName: 'Old',
  });
  await assertSucceeds(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}`), {
      firstName: 'New',
      phone: '2000',
    }),
  );
});

allow('admin lists required root user profiles', async () => {
  await seedAdmin();
  await seed(`users/${PARTY_A}`, { uid: PARTY_A, firstName: 'Party' });
  const snapshot = await assertSucceeds(getDocs(collection(dbFor(ADMIN), 'users')));
  assert.equal(snapshot.size, 2);
});

deny('admin role with a password-only token cannot list user profiles', async () => {
  await seedAdmin();
  await assertFails(getDocs(collection(dbFor(ADMIN, {}), 'users')));
});

deny('malformed second-factor claim does not grant admin reads', async () => {
  await seedAdmin();
  await assertFails(getDocs(collection(dbFor(ADMIN, {firebase: {sign_in_second_factor: true}}), 'users')));
});

deny('TOTP claim without authoritative admin role cannot list user profiles', async () => {
  await seed(`users/${OUTSIDER}`, {uid: OUTSIDER, role: 'user'});
  await assertFails(getDocs(collection(dbFor(OUTSIDER, {firebase: {sign_in_second_factor: 'totp'}}), 'users')));
});

deny('unauthenticated caller cannot list user profiles', async () => {
  await assertFails(getDocs(collection(unauthenticatedDb(), 'users')));
});

deny('SUPERSEDED BY TRUSTED BACKEND: admin direct insurance-number root patch is denied', async () => {
  await seedAdmin();
  await seed(`users/${PARTY_A}`, { uid: PARTY_A, insuranceNumber: 'OLD-1' });
  await assertFails(
    updateDoc(doc(dbFor(ADMIN), `users/${PARTY_A}`), {
      insuranceNumber: 'NEW-1',
    }),
  );
});

deny('user cannot self-create role admin', async () => {
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}`), {
      uid: PARTY_A,
      role: 'admin',
    }),
  );
});

deny('user cannot self-create role superAdmin', async () => {
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}`), {
      uid: PARTY_A,
      role: 'superAdmin',
    }),
  );
});

deny('user cannot create another user root profile', async () => {
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_B}`), { uid: PARTY_B }),
  );
});

deny('unauthenticated user cannot create a root profile', async () => {
  await assertFails(
    setDoc(doc(unauthenticatedDb(), `users/${PARTY_A}`), { uid: PARTY_A }),
  );
});

deny('user cannot escalate role on update', async () => {
  await seed(`users/${PARTY_A}`, { uid: PARTY_A, role: 'user' });
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}`), { role: 'admin' }),
  );
});

deny('user cannot mutate root uid', async () => {
  await seed(`users/${PARTY_A}`, { uid: PARTY_A });
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}`), { uid: OUTSIDER }),
  );
});

deny('user cannot change root email', async () => {
  await seed(`users/${PARTY_A}`, {
    uid: PARTY_A,
    email: `${PARTY_A}@example.test`,
  });
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}`), {
      email: 'spoof@example.test',
    }),
  );
});

deny('user cannot set insurance number on root create', async () => {
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}`), {
      uid: PARTY_A,
      insuranceNumber: 'CLAIMED-1',
    }),
  );
});

deny('user cannot directly reassign root insurance number', async () => {
  await seed(`users/${PARTY_A}`, { uid: PARTY_A, insuranceNumber: 'OLD-1' });
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}`), {
      insuranceNumber: 'NEW-1',
    }),
  );
});

deny('admin cannot alter ordinary root profile fields', async () => {
  await seedAdmin();
  await seed(`users/${PARTY_A}`, { uid: PARTY_A, firstName: 'Party' });
  await assertFails(
    updateDoc(doc(dbFor(ADMIN), `users/${PARTY_A}`), { firstName: 'Admin edit' }),
  );
});

allow('Party A creates a draft master constat', async () => {
  await assertSucceeds(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), draftData()),
  );
});

allow('Party A updates legitimate draft fields', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, draftData());
  await assertSucceeds(
    setDoc(
      doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`),
      { notes: 'new draft note', updatedAt: LATER },
      { merge: true },
    ),
  );
});

allow('Party A submits a stable-ID draft', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, draftData());
  await assertSucceeds(
    setDoc(
      doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`),
      { ...draftData(), status: 'submitted', clientRequestId: CONSTAT_ID },
      { merge: true },
    ),
  );
});

allow('Party A submits with a distinct stable clientRequestId', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, draftData());
  await assertSucceeds(
    setDoc(
      doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`),
      { ...draftData(), status: 'submitted', clientRequestId: 'request-stable' },
      { merge: true },
    ),
  );
});

allow('Party A directly creates the current missing submitted form', async () => {
  await assertSucceeds(
    setDoc(
      doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`),
      draftData({ status: 'submitted', clientRequestId: CONSTAT_ID }),
    ),
  );
});

allow('Party A directly creates submitted with a distinct stable clientRequestId', async () => {
  await assertSucceeds(
    setDoc(
      doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`),
      draftData({ status: 'submitted', clientRequestId: 'request-stable' }),
    ),
  );
});

deny('Party A cannot replace an established clientRequestId during submit', async () => {
  await seed(
    `users/${PARTY_A}/constats/${CONSTAT_ID}`,
    draftData({ clientRequestId: 'request-stable' }),
  );
  await assertFails(
    setDoc(
      doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`),
      { status: 'submitted', clientRequestId: 'request-replaced' },
      { merge: true },
    ),
  );
});

allow('Party A reads submitted authoritative same-ID state', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  const snapshot = await assertSucceeds(
    getDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`)),
  );
  assert.equal(snapshot.data().id, CONSTAT_ID);
  assert.equal(snapshot.data().status, 'submitted');
});

allow('Party A deletes a draft', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, draftData());
  await assertSucceeds(
    deleteDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`)),
  );
});

deny('unauthenticated user cannot read a master constat', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertFails(
    getDoc(doc(unauthenticatedDb(), `users/${PARTY_A}/constats/${CONSTAT_ID}`)),
  );
});

deny('unauthenticated user cannot write a master constat', async () => {
  await assertFails(
    setDoc(
      doc(unauthenticatedDb(), `users/${PARTY_A}/constats/${CONSTAT_ID}`),
      draftData(),
    ),
  );
});

deny('outsider cannot read a master constat', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertFails(
    getDoc(doc(dbFor(OUTSIDER), `users/${PARTY_A}/constats/${CONSTAT_ID}`)),
  );
});

deny('outsider cannot update a master constat', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertFails(
    updateDoc(doc(dbFor(OUTSIDER), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      notes: 'tampered',
    }),
  );
});

deny('Party A cannot create a constat under another owner', async () => {
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_B}/constats/${CONSTAT_ID}`), {
      ...draftData(),
      userId: PARTY_B,
    }),
  );
});

deny('Party A cannot create with mismatched document id', async () => {
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      ...draftData(),
      id: 'different-id',
    }),
  );
});

deny('Party A cannot mutate immutable master identity', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, draftData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      userId: OUTSIDER,
    }),
  );
});

deny('stale draft set is denied after submit', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, draftData());
  const reference = doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`);
  await assertSucceeds(
    setDoc(reference, { status: 'submitted', clientRequestId: CONSTAT_ID }, { merge: true }),
  );
  await assertFails(
    setDoc(reference, draftData({ notes: 'stale write' }), { merge: true }),
  );
});

deny('submitted to draft regression is denied', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      status: 'draft',
    }),
  );
});

deny('Party A cannot delete submitted constat', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertFails(
    deleteDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`)),
  );
});

deny('Party A cannot write Party B fields', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, correctionData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      partyBDriverSnapshot: { fullName: 'spoof' },
    }),
  );
});

allow('assigned Party B reads cross-user submitted master', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertSucceeds(
    getDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`)),
  );
});

deny('wrong Party B cannot read cross-user master', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertFails(
    getDoc(doc(dbFor(PARTY_B_2), `users/${PARTY_A}/constats/${CONSTAT_ID}`)),
  );
});

allow('assigned Party B saves driver snapshot', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertSucceeds(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      partyBDriverSnapshot: { fullName: 'Party B', licenseNumber: 'B-1' },
      updatedAt: LATER,
    }),
  );
});

allow('assigned Party B saves vehicle snapshot', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertSucceeds(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      partyBVehicleSnapshot: { brand: 'Axiora', plateNumber: 'B-PLATE' },
      updatedAt: LATER,
    }),
  );
});

allow('assigned Party B saves insurance snapshot with actor metadata', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertSucceeds(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      partyBInsuranceSnapshot: { companyName: 'Secure Co', insuranceNumber: 'B-INS' },
      partyBCompletedAt: LATER,
      partyBCompletedByUid: PARTY_B,
      updatedAt: LATER,
    }),
  );
});

deny('Party B cannot change Party A evidence', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      driverSnapshot: { fullName: 'tampered A' },
    }),
  );
});

deny('Party B cannot change master userId', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      userId: PARTY_B,
    }),
  );
});

deny('Party B cannot change master id or clientRequestId', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      id: 'other',
      clientRequestId: 'other',
    }),
  );
});

deny('generic Party B edit cannot change approvalStatus', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      partyBDriverSnapshot: { fullName: 'Party B' },
      approvalStatus: 'accepted',
      updatedAt: LATER,
    }),
  );
});

deny('Party B edit outside pending state', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'accepted' }));
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      partyBDriverSnapshot: { fullName: 'late edit' },
      updatedAt: LATER,
    }),
  );
});

deny('Party B insurance completion cannot spoof actor', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      partyBInsuranceSnapshot: { companyName: 'Secure Co' },
      partyBCompletedAt: LATER,
      partyBCompletedByUid: OUTSIDER,
      updatedAt: LATER,
    }),
  );
});

allow('assigned Party B confirms pending constat', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertSucceeds(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'accepted',
      approvalResponse: 'accepted',
      approvalRespondedAt: LATER,
      updatedAt: LATER,
      partyBConfirmedAt: LATER,
      partyBConfirmedByUid: PARTY_B,
    }),
  );
});

deny('wrong Party B cannot confirm', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B_2), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'accepted',
      approvalResponse: 'accepted',
      approvalRespondedAt: LATER,
      updatedAt: LATER,
      partyBConfirmedAt: LATER,
      partyBConfirmedByUid: PARTY_B_2,
    }),
  );
});

deny('confirm from non-pending state', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, correctionData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'accepted',
      approvalResponse: 'accepted',
      approvalRespondedAt: LATER,
      updatedAt: LATER,
      partyBConfirmedAt: LATER,
      partyBConfirmedByUid: PARTY_B,
    }),
  );
});

allow('assigned Party B rejects pending constat with reason', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertSucceeds(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'rejected',
      approvalResponse: 'rejected',
      approvalRespondedAt: LATER,
      updatedAt: LATER,
      partyBRejectedAt: LATER,
      partyBRejectedByUid: PARTY_B,
      partyBRejectionReason: 'Evidence does not match',
    }),
  );
});

deny('reject with empty reason', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'rejected',
      approvalResponse: 'rejected',
      approvalRespondedAt: LATER,
      updatedAt: LATER,
      partyBRejectedAt: LATER,
      partyBRejectedByUid: PARTY_B,
      partyBRejectionReason: '',
    }),
  );
});

deny('reject from wrong state', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'accepted' }));
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'rejected',
      approvalResponse: 'rejected',
      approvalRespondedAt: LATER,
      updatedAt: LATER,
      partyBRejectedAt: LATER,
      partyBRejectedByUid: PARTY_B,
      partyBRejectionReason: 'late rejection',
    }),
  );
});

allow('Party B appends exactly one correction request', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  const appended = correctionRequest();
  await assertSucceeds(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'correction',
      correctionReason: appended.reason,
      updatedAt: LATER,
      partyBCorrectionRequests: [appended],
    }),
  );
});

deny('correction append cannot spoof requester', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  const appended = correctionRequest({ requestedByUid: OUTSIDER });
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'correction',
      correctionReason: appended.reason,
      updatedAt: LATER,
      partyBCorrectionRequests: [appended],
    }),
  );
});

deny('correction append cannot use empty reason', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  const appended = correctionRequest({ reason: '' });
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'correction',
      correctionReason: '',
      updatedAt: LATER,
      partyBCorrectionRequests: [appended],
    }),
  );
});

deny('correction transition from wrong state', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'accepted' }));
  const appended = correctionRequest();
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'correction',
      correctionReason: appended.reason,
      updatedAt: LATER,
      partyBCorrectionRequests: [appended],
    }),
  );
});

deny('correction history deletion is denied', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, correctionData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      partyBCorrectionRequests: [],
    }),
  );
});

deny('Party B cannot modify prior correction history while appending', async () => {
  const old = correctionRequest({
    id: 'old',
    resolvedAt: NOW,
    resolvedByUid: PARTY_A,
  });
  await seed(
    `users/${PARTY_A}/constats/${CONSTAT_ID}`,
    submittedData({ partyBCorrectionRequests: [old] }),
  );
  const modifiedOld = { ...old, reason: 'modified history' };
  const appended = correctionRequest({ id: 'new' });
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'correction',
      correctionReason: appended.reason,
      updatedAt: LATER,
      partyBCorrectionRequests: [modifiedOld, appended],
    }),
  );
});

deny('Party B cannot append while an earlier request remains unresolved', async () => {
  const old = correctionRequest({ id: 'old' });
  await seed(
    `users/${PARTY_A}/constats/${CONSTAT_ID}`,
    submittedData({ partyBCorrectionRequests: [old] }),
  );
  const appended = correctionRequest({ id: 'new' });
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'correction',
      correctionReason: appended.reason,
      updatedAt: LATER,
      partyBCorrectionRequests: [old, appended],
    }),
  );
});

allow('Party A saves targeted correction data', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, correctionData());
  await assertSucceeds(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      accidentDescription: 'Corrected description',
      notes: 'Corrected evidence note',
      updatedAt: LATER,
    }),
  );
});

allow('Party A saves targeted correction data for historical alias', async () => {
  await seed(
    `users/${PARTY_A}/constats/${CONSTAT_ID}`,
    correctionData({ approvalStatus: 'correction_requested' }),
  );
  await assertSucceeds(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      notes: 'Historical correction data',
      updatedAt: LATER,
    }),
  );
});

deny('Party A correction data save cannot change approvalStatus', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, correctionData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      notes: 'Corrected',
      approvalStatus: 'pending',
      updatedAt: LATER,
    }),
  );
});

deny('Party A correction data save cannot replace history', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, correctionData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      partyBCorrectionRequests: [correctionRequest({ reason: 'rewritten' })],
    }),
  );
});

allow('Party A resolves exact last active request and reconfirms', async () => {
  const active = correctionRequest();
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, correctionData({
    partyBCorrectionRequests: [active],
  }));
  await assertSucceeds(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'pending',
      approvalRequestedAt: LATER,
      partyAReconfirmedAt: LATER,
      updatedAt: LATER,
      partyBRejectionReason: null,
      partyBRejectedAt: null,
      partyBRejectedByUid: null,
      partyBConfirmedAt: null,
      partyBConfirmedByUid: null,
      correctionReason: null,
      partyBCorrectionRequests: [{
        ...active,
        resolvedAt: LATER,
        resolvedByUid: PARTY_A,
      }],
    }),
  );
});

deny('reconfirm cannot modify old correction reason', async () => {
  const active = correctionRequest();
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, correctionData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'pending', approvalRequestedAt: LATER,
      partyAReconfirmedAt: LATER, updatedAt: LATER,
      partyBRejectionReason: null, partyBRejectedAt: null,
      partyBRejectedByUid: null, partyBConfirmedAt: null,
      partyBConfirmedByUid: null, correctionReason: null,
      partyBCorrectionRequests: [{
        ...active,
        reason: 'rewritten',
        resolvedAt: LATER,
        resolvedByUid: PARTY_A,
      }],
    }),
  );
});

deny('reconfirm cannot modify requestedByUid', async () => {
  const active = correctionRequest();
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, correctionData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'pending', approvalRequestedAt: LATER,
      partyAReconfirmedAt: LATER, updatedAt: LATER,
      partyBRejectionReason: null, partyBRejectedAt: null,
      partyBRejectedByUid: null, partyBConfirmedAt: null,
      partyBConfirmedByUid: null, correctionReason: null,
      partyBCorrectionRequests: [{
        ...active,
        requestedByUid: OUTSIDER,
        resolvedAt: LATER,
        resolvedByUid: PARTY_A,
      }],
    }),
  );
});

deny('reconfirm cannot resolve already resolved request', async () => {
  const resolved = correctionRequest({ resolvedAt: NOW, resolvedByUid: PARTY_A });
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, correctionData({
    partyBCorrectionRequests: [resolved],
  }));
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'pending', approvalRequestedAt: LATER,
      partyAReconfirmedAt: LATER, updatedAt: LATER,
      partyBRejectionReason: null, partyBRejectedAt: null,
      partyBRejectedByUid: null, partyBConfirmedAt: null,
      partyBConfirmedByUid: null, correctionReason: null,
      partyBCorrectionRequests: [resolved],
    }),
  );
});

deny('reconfirm cannot resolve a stale non-last request', async () => {
  const stale = correctionRequest({ id: 'stale' });
  const active = correctionRequest({ id: 'active' });
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, correctionData({
    partyBCorrectionRequests: [stale, active],
  }));
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'pending', approvalRequestedAt: LATER,
      partyAReconfirmedAt: LATER, updatedAt: LATER,
      partyBRejectionReason: null, partyBRejectedAt: null,
      partyBRejectedByUid: null, partyBConfirmedAt: null,
      partyBConfirmedByUid: null, correctionReason: null,
      partyBCorrectionRequests: [
        { ...stale, resolvedAt: LATER, resolvedByUid: PARTY_A },
        active,
      ],
    }),
  );
});

deny('reconfirm arbitrary list replacement is denied', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, correctionData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      approvalStatus: 'pending', approvalRequestedAt: LATER,
      partyAReconfirmedAt: LATER, updatedAt: LATER,
      partyBRejectionReason: null, partyBRejectedAt: null,
      partyBRejectedByUid: null, partyBConfirmedAt: null,
      partyBConfirmedByUid: null, correctionReason: null,
      partyBCorrectionRequests: [{
        ...correctionRequest({ id: 'replacement' }),
        resolvedAt: LATER,
        resolvedByUid: PARTY_A,
      }],
    }),
  );
});

allow('admin reads master constat', async () => {
  await seedAdmin();
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'accepted' }));
  await assertSucceeds(
    getDoc(doc(dbFor(ADMIN), `users/${PARTY_A}/constats/${CONSTAT_ID}`)),
  );
});

deny('SUPERSEDED BY TRUSTED BACKEND: admin direct master approval is denied', async () => {
  await seedAdmin();
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'accepted' }));
  await assertFails(
    updateDoc(doc(dbFor(ADMIN), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      adminReviewStatus: 'approved',
      adminReviewedAt: LATER,
      adminReviewedByUid: ADMIN,
    }),
  );
});

deny('SUPERSEDED BY TRUSTED BACKEND: admin direct master rejection is denied', async () => {
  await seedAdmin();
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'accepted' }));
  await assertFails(
    updateDoc(doc(dbFor(ADMIN), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      adminReviewStatus: 'rejected',
      adminReviewComment: 'Insufficient evidence',
      adminReviewedAt: LATER,
      adminReviewedByUid: ADMIN,
    }),
  );
});

deny('admin cannot alter participant evidence', async () => {
  await seedAdmin();
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'accepted' }));
  await assertFails(
    updateDoc(doc(dbFor(ADMIN), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      driverSnapshot: { fullName: 'admin rewrite' },
    }),
  );
});

deny('participant cannot alter admin result', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'accepted' }));
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      adminReviewStatus: 'approved',
    }),
  );
});

deny('participant cannot edit after waiting-admin', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'accepted' }));
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      partyBVehicleSnapshot: { brand: 'late' },
      updatedAt: LATER,
    }),
  );
});

deny('participant cannot edit after final admin state', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({
    approvalStatus: 'accepted',
    adminReviewStatus: 'approved',
  }));
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/constats/${CONSTAT_ID}`), {
      notes: 'late evidence edit',
    }),
  );
});

allow('Party B writes accepted-state response notification to Party A', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'accepted' }));
  const id = `notif_response_${CONSTAT_ID}`;
  await assertSucceeds(
    setDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/notifications/${id}`), notificationData({
      id, userId: PARTY_A, type: 'constat_response',
      title: 'Constat accepted',
      body: 'The other party has accepted your constat.',
    })),
  );
});

allow('Party B writes correction notification to Party A', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, correctionData());
  const id = `notif_correction_${CONSTAT_ID}`;
  await assertSucceeds(
    setDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/notifications/${id}`), notificationData({
      id, userId: PARTY_A, type: 'constat_response',
      title: 'Correction Requested',
      body: 'The other party has requested corrections to the constat.',
    })),
  );
});

allow('Party B writes rejected-state response notification to Party A', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'rejected' }));
  const id = `notif_response_${CONSTAT_ID}`;
  await assertSucceeds(
    setDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/notifications/${id}`), notificationData({
      id, userId: PARTY_A, type: 'constat_response',
      title: 'Constat rejected',
      body: 'The other party has rejected your constat.',
    })),
  );
});

allow('Party A writes reconfirm notification to assigned Party B', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({
    partyAReconfirmedAt: LATER,
  }));
  const id = `notif_reconfirm_${CONSTAT_ID}`;
  await assertSucceeds(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_B}/notifications/${id}`), notificationData({
      id, userId: PARTY_B, type: 'constat_request',
      title: 'Constat Corrected',
      body: 'The constat has been corrected. Please review it again.',
    })),
  );
});

deny('SUPERSEDED BY TRUSTED BACKEND: admin decision notification fabrication is denied', async () => {
  await seedAdmin();
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({
    approvalStatus: 'accepted', adminReviewStatus: 'approved',
  }));
  const id = `notif_admin_approved_${CONSTAT_ID}`;
  await assertFails(
    setDoc(doc(dbFor(ADMIN), `users/${PARTY_B}/notifications/${id}`), notificationData({
      id, userId: PARTY_B, type: 'admin_approval',
      title: 'Constat approuve', body: 'Admin decision',
    })),
  );
});

allow('notification owner marks own notification read', async () => {
  await seed(`users/${PARTY_A}/notifications/n1`, {
    id: 'n1', userId: PARTY_A, type: 'info', title: 'Info', body: 'Body',
    read: false, createdAt: NOW,
  });
  await assertSucceeds(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/notifications/n1`), { read: true }),
  );
});

deny('outsider cannot write arbitrary inbox notification', async () => {
  const id = `notif_response_${CONSTAT_ID}`;
  await assertFails(
    setDoc(doc(dbFor(OUTSIDER), `users/${PARTY_A}/notifications/${id}`), notificationData({
      id, userId: PARTY_A, type: 'constat_response',
      title: 'Constat accepted',
      body: 'The other party has accepted your constat.',
    })),
  );
});

deny('Party A cannot notify unrelated Party B', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ partyAReconfirmedAt: LATER }));
  const id = `notif_reconfirm_${CONSTAT_ID}`;
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_B_2}/notifications/${id}`), notificationData({
      id, userId: PARTY_B_2, type: 'constat_request',
      title: 'Constat Corrected',
      body: 'The constat has been corrected. Please review it again.',
    })),
  );
});

deny('Party B cannot notify unrelated Party A', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'accepted' }));
  const id = `notif_response_${CONSTAT_ID}`;
  await assertFails(
    setDoc(doc(dbFor(PARTY_B), `users/${OUTSIDER}/notifications/${id}`), notificationData({
      id, userId: OUTSIDER, type: 'constat_response',
      title: 'Constat accepted',
      body: 'The other party has accepted your constat.',
    })),
  );
});

deny('notification sender cannot spoof ownerUid', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'accepted' }));
  const id = `notif_response_${CONSTAT_ID}`;
  await assertFails(
    setDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/notifications/${id}`), notificationData({
      id, userId: PARTY_A, type: 'constat_response',
      title: 'Constat accepted',
      body: 'The other party has accepted your constat.',
      ownerUid: OUTSIDER,
    })),
  );
});

deny('notification sender cannot spoof constatId', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'accepted' }));
  const id = 'notif_response_fake';
  await assertFails(
    setDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/notifications/${id}`), notificationData({
      id, userId: PARTY_A, type: 'constat_response',
      title: 'Constat accepted',
      body: 'The other party has accepted your constat.',
      constatId: 'fake',
    })),
  );
});

deny('wrong notification type for authoritative state', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData({ approvalStatus: 'accepted' }));
  const id = `notif_response_${CONSTAT_ID}`;
  await assertFails(
    setDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/notifications/${id}`), notificationData({
      id, userId: PARTY_A, type: 'constat_request',
      title: 'Constat accepted',
      body: 'The other party has accepted your constat.',
    })),
  );
});

deny('notification for nonexistent master constat', async () => {
  const id = `notif_response_${CONSTAT_ID}`;
  await assertFails(
    setDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/notifications/${id}`), notificationData({
      id, userId: PARTY_A, type: 'constat_response',
      title: 'Constat accepted',
      body: 'The other party has accepted your constat.',
    })),
  );
});

deny('initial Party A handoff notification remains blocked', async () => {
  await seed(`users/${PARTY_A}/constats/${CONSTAT_ID}`, submittedData());
  const id = `notif_${CONSTAT_ID}`;
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_B}/notifications/${id}`), notificationData({
      id, userId: PARTY_B, type: 'constat_request',
      title: 'New constat request',
      body: 'A constat is waiting for your review.',
    })),
  );
});

deny('notification recipient cannot mark read false', async () => {
  await seed(`users/${PARTY_A}/notifications/n1`, {
    id: 'n1', userId: PARTY_A, type: 'info', title: 'Info', body: 'Body',
    read: true, createdAt: NOW,
  });
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/notifications/n1`), { read: false }),
  );
});

allow('owner reads own scan document', async () => {
  await seed(`users/${PARTY_A}/scans/scan-1`, { id: 'scan-1', userId: PARTY_A });
  await assertSucceeds(getDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/scans/scan-1`)));
});

allow('admin reads scan for review', async () => {
  await seedAdmin();
  await seed(`users/${PARTY_A}/scans/scan-1`, { id: 'scan-1', userId: PARTY_A });
  await assertSucceeds(getDoc(doc(dbFor(ADMIN), `users/${PARTY_A}/scans/scan-1`)));
});

deny('Party B cannot read owner scan subcollection', async () => {
  await seed(`users/${PARTY_A}/scans/scan-1`, { id: 'scan-1', userId: PARTY_A });
  await assertFails(getDoc(doc(dbFor(PARTY_B), `users/${PARTY_A}/scans/scan-1`)));
});

allow('owner creates an identity-bound scan document', async () => {
  await assertSucceeds(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/scans/scan-1`), {
      id: 'scan-1', userId: PARTY_A, createdAt: NOW,
    }),
  );
});

deny('owner cannot create a scan for another identity', async () => {
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/scans/scan-1`), {
      id: 'scan-1', userId: PARTY_B, createdAt: NOW,
    }),
  );
});

allow('owner creates a durable driver profile', async () => {
  await assertSucceeds(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/profile/driver`), {
      id: 'driver-main', userId: PARTY_A, fullName: 'Driver A',
      isPrimary: true, verificationStatus: 'confirmed',
      createdAt: NOW, updatedAt: NOW,
    }),
  );
});

deny('owner cannot create a driver profile for another identity', async () => {
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/profile/driver`), {
      id: 'driver-main', userId: PARTY_B, fullName: 'Driver B',
      isPrimary: true, verificationStatus: 'confirmed',
      createdAt: NOW, updatedAt: NOW,
    }),
  );
});

allow('owner reads own insurance profile subdocument', async () => {
  await seed(`users/${PARTY_A}/profile/insurance`, { insuranceNumber: 'OLD-1' });
  await assertSucceeds(
    getDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/profile/insurance`)),
  );
});

allow('owner creates own insurance profile with registered identity', async () => {
  await seed(`users/${PARTY_A}`, {
    uid: PARTY_A, insuranceNumber: 'OLD-1',
  });
  await assertSucceeds(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/profile/insurance`), {
      id: 'insurance-main', userId: PARTY_A,
      contractNumber: 'OLD-1', insuranceNumber: 'OLD-1',
      companyName: 'Old Co', isPrimary: true,
      verificationStatus: 'confirmed', createdAt: NOW, updatedAt: NOW,
    }),
  );
});

deny('owner cannot create insurance profile with a mismatched identity', async () => {
  await seed(`users/${PARTY_A}`, {
    uid: PARTY_A, insuranceNumber: 'OLD-1',
  });
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/profile/insurance`), {
      id: 'insurance-main', userId: PARTY_A,
      contractNumber: 'FORGED-1', insuranceNumber: 'FORGED-1',
      companyName: 'Old Co', isPrimary: true,
      verificationStatus: 'confirmed', createdAt: NOW, updatedAt: NOW,
    }),
  );
});

allow('owner updates non-privileged insurance profile fields', async () => {
  await seed(`users/${PARTY_A}/profile/insurance`, {
    insuranceNumber: 'OLD-1', companyName: 'Old Co', updatedAt: NOW,
  });
  await assertSucceeds(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/profile/insurance`), {
      companyName: 'New Co', updatedAt: LATER,
    }),
  );
});

allow('admin reads required insurance profile subdocument', async () => {
  await seedAdmin();
  await seed(`users/${PARTY_A}/profile/insurance`, { insuranceNumber: 'OLD-1' });
  await assertSucceeds(
    getDoc(doc(dbFor(ADMIN), `users/${PARTY_A}/profile/insurance`)),
  );
});

deny('SUPERSEDED BY TRUSTED BACKEND: admin direct insurance profile identity patch is denied', async () => {
  await seedAdmin();
  await seed(`users/${PARTY_A}/profile/insurance`, { insuranceNumber: 'OLD-1', updatedAt: NOW });
  await assertFails(
    updateDoc(doc(dbFor(ADMIN), `users/${PARTY_A}/profile/insurance`), {
      insuranceNumber: 'NEW-1', updatedAt: serverTimestamp(),
    }),
  );
});

deny('owner cannot override insurance identity in profile subdocument', async () => {
  await seed(`users/${PARTY_A}/profile/insurance`, { insuranceNumber: 'OLD-1' });
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), `users/${PARTY_A}/profile/insurance`), {
      insuranceNumber: 'NEW-1',
    }),
  );
});

allow('admin reads approved_constats queue', async () => {
  await seedAdmin();
  await seed(`approved_constats/${CONSTAT_ID}`, { approvalStatus: 'accepted' });
  await assertSucceeds(getDocs(collection(dbFor(ADMIN), 'approved_constats')));
});

deny('SUPERSEDED BY TRUSTED BACKEND: admin direct approved mirror update is denied', async () => {
  await seedAdmin();
  await seed(`approved_constats/${CONSTAT_ID}`, { approvalStatus: 'accepted' });
  await assertFails(
    updateDoc(doc(dbFor(ADMIN), `approved_constats/${CONSTAT_ID}`), {
      adminReviewStatus: 'approved', adminReviewedAt: LATER,
      adminReviewedByUid: ADMIN,
    }),
  );
});

deny('Party A cannot create approved mirror', async () => {
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), `approved_constats/${CONSTAT_ID}`), {
      ownerUid: PARTY_A, approverUid: PARTY_B, approvalStatus: 'accepted',
    }),
  );
});

deny('Party B cannot create approved mirror', async () => {
  await assertFails(
    setDoc(doc(dbFor(PARTY_B), `approved_constats/${CONSTAT_ID}`), {
      ownerUid: PARTY_A, approverUid: PARTY_B, approvalStatus: 'accepted',
    }),
  );
});

deny('outsider cannot create approved mirror', async () => {
  await assertFails(
    setDoc(doc(dbFor(OUTSIDER), `approved_constats/${CONSTAT_ID}`), {
      ownerUid: PARTY_A, approverUid: PARTY_B, approvalStatus: 'accepted',
    }),
  );
});

deny('participant cannot update approved mirror', async () => {
  await seed(`approved_constats/${CONSTAT_ID}`, {
    ownerUid: PARTY_A, approverUid: PARTY_B, approvalStatus: 'accepted',
  });
  await assertFails(
    updateDoc(doc(dbFor(PARTY_B), `approved_constats/${CONSTAT_ID}`), {
      notes: 'tampered',
    }),
  );
});

deny('participant cannot delete approved mirror', async () => {
  await seed(`approved_constats/${CONSTAT_ID}`, {
    ownerUid: PARTY_A, approverUid: PARTY_B, approvalStatus: 'accepted',
  });
  await assertFails(deleteDoc(doc(dbFor(PARTY_A), `approved_constats/${CONSTAT_ID}`)));
});

deny('participant cannot read approved mirror', async () => {
  await seed(`approved_constats/${CONSTAT_ID}`, {
    ownerUid: PARTY_A, approverUid: PARTY_B, approvalStatus: 'accepted',
  });
  await assertFails(getDoc(doc(dbFor(PARTY_A), `approved_constats/${CONSTAT_ID}`)));
});

allow('normal user creates own pending insurance change request', async () => {
  await assertSucceeds(
    setDoc(doc(dbFor(PARTY_A), 'insurance_change_requests/change-1'), changeRequestData()),
  );
});

allow('normal user reads own insurance change request', async () => {
  await seed('insurance_change_requests/change-1', changeRequestData());
  await assertSucceeds(
    getDoc(doc(dbFor(PARTY_A), 'insurance_change_requests/change-1')),
  );
});

allow('admin reads insurance change requests', async () => {
  await seedAdmin();
  await seed('insurance_change_requests/change-1', changeRequestData());
  await assertSucceeds(getDocs(collection(dbFor(ADMIN), 'insurance_change_requests')));
});

deny('SUPERSEDED BY TRUSTED BACKEND: admin direct insurance request approval is denied', async () => {
  await seedAdmin();
  await seed('insurance_change_requests/change-1', changeRequestData());
  await assertFails(
    updateDoc(doc(dbFor(ADMIN), 'insurance_change_requests/change-1'), {
      status: 'approved', reviewedAt: serverTimestamp(),
      reviewedBy: `${ADMIN}@example.test`,
    }),
  );
});

deny('SUPERSEDED BY TRUSTED BACKEND: admin direct insurance mapping create is denied', async () => {
  await seedAdmin();
  await assertFails(
    setDoc(doc(dbFor(ADMIN), 'insurance_users/NEW-1'), {
      uid: PARTY_A, fullName: 'Party A', email: `${PARTY_A}@example.test`,
      createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
    }),
  );
});

allow('mapping owner reads only own insurance mapping', async () => {
  await seed('insurance_users/OWN-1', { uid: PARTY_A, createdAt: NOW });
  await assertSucceeds(getDoc(doc(dbFor(PARTY_A), 'insurance_users/OWN-1')));
});

deny('normal user cannot claim another UID insurance mapping', async () => {
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), 'insurance_users/CLAIM-1'), {
      uid: PARTY_B, createdAt: serverTimestamp(),
    }),
  );
});

deny('normal user cannot create even self-claimed insurance mapping', async () => {
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), 'insurance_users/CLAIM-1'), {
      uid: PARTY_A, createdAt: serverTimestamp(),
    }),
  );
});

deny('normal user cannot overwrite another insurance mapping', async () => {
  await seed('insurance_users/TAKEN-1', { uid: PARTY_B, createdAt: NOW });
  await assertFails(
    setDoc(doc(dbFor(PARTY_A), 'insurance_users/TAKEN-1'), {
      uid: PARTY_A, createdAt: serverTimestamp(),
    }),
  );
});

deny('outsider cannot read private insurance mapping', async () => {
  await seed('insurance_users/PRIVATE-1', { uid: PARTY_A, createdAt: NOW });
  await assertFails(getDoc(doc(dbFor(OUTSIDER), 'insurance_users/PRIVATE-1')));
});

deny('unauthenticated insurance lookup remains blocked', async () => {
  await seed('insurance_users/PRIVATE-1', { uid: PARTY_A, createdAt: NOW });
  await assertFails(getDoc(doc(unauthenticatedDb(), 'insurance_users/PRIVATE-1')));
});

deny('normal user cannot approve own insurance change request', async () => {
  await seed('insurance_change_requests/change-1', changeRequestData());
  await assertFails(
    updateDoc(doc(dbFor(PARTY_A), 'insurance_change_requests/change-1'), {
      status: 'approved', reviewedAt: serverTimestamp(), reviewedBy: PARTY_A,
    }),
  );
});

deny('normal user cannot create change request for another user', async () => {
  await assertFails(
    setDoc(
      doc(dbFor(PARTY_A), 'insurance_change_requests/change-1'),
      changeRequestData({ userId: PARTY_B }),
    ),
  );
});

deny('admin review cannot alter request identity or evidence', async () => {
  await seedAdmin();
  await seed('insurance_change_requests/change-1', changeRequestData());
  await assertFails(
    updateDoc(doc(dbFor(ADMIN), 'insurance_change_requests/change-1'), {
      status: 'approved', reviewedAt: serverTimestamp(),
      reviewedBy: `${ADMIN}@example.test`, requestedInsuranceNumber: 'TAMPERED',
    }),
  );
});

deny('admin cannot reassign an existing insurance mapping UID', async () => {
  await seedAdmin();
  await seed('insurance_users/TAKEN-1', { uid: PARTY_B, createdAt: NOW });
  await assertFails(
    updateDoc(doc(dbFor(ADMIN), 'insurance_users/TAKEN-1'), {
      uid: PARTY_A, updatedAt: serverTimestamp(),
    }),
  );
});

// Part 5 trusted-backend cutover attack additions. These complement the eight
// superseded positive client-admin cases above.
deny('PART 5 CUTOVER: admin client cannot create approved_constats mirror', async () => {
  await seedAdmin();
  await assertFails(
    setDoc(doc(dbFor(ADMIN), `approved_constats/${CONSTAT_ID}`), {
      id: CONSTAT_ID, userId: PARTY_A, ownerUid: PARTY_A,
      approverUid: PARTY_B, status: 'submitted', approvalStatus: 'accepted',
    }),
  );
});

deny('PART 5 CUTOVER: admin client cannot mutate owned insurance mapping metadata', async () => {
  await seedAdmin();
  await seed('insurance_users/OLD-1', { uid: PARTY_A, status: 'active', createdAt: NOW });
  await assertFails(
    updateDoc(doc(dbFor(ADMIN), 'insurance_users/OLD-1'), {
      status: 'changed', replacedBy: 'NEW-1', updatedAt: serverTimestamp(),
    }),
  );
});

deny('PART 5 CUTOVER: admin client cannot reject insurance change request', async () => {
  await seedAdmin();
  await seed('insurance_change_requests/change-1', changeRequestData());
  await assertFails(
    updateDoc(doc(dbFor(ADMIN), 'insurance_change_requests/change-1'), {
      status: 'rejected', reviewedAt: serverTimestamp(),
      reviewedBy: ADMIN, adminComment: 'Client-side rejection attempt',
    }),
  );
});
