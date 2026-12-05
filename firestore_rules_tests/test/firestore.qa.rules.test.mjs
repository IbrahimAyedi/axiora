import {after, before, test} from 'node:test';
import {randomUUID} from 'node:crypto';
import {deepEqual, equal} from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {deleteField, doc, getDocFromServer, setDoc, updateDoc} from 'firebase/firestore';

const PROJECT_ID = 'demo-axiora-01';
const OWNER = `qa-owner-${randomUUID()}`;
const CONSTAT = 'qa-constat';
const NOW = '2026-10-26T00:00:00.000Z';
const GPS = {accidentLatitude: 12.5, accidentLongitude: -42.25};
let environment;

function draft(overrides = {}) {
  return {
    id: CONSTAT,
    userId: OWNER,
    referenceNumber: 'QA-2026-0001',
    status: 'draft',
    photoScanIds: [],
    supportingDocumentScanIds: [],
    isAutoFilled: false,
    createdAt: NOW,
    updatedAt: NOW,
    approvalStatus: 'none',
    officialForm: {partyA: {signature: []}, partyB: {signature: []}},
    ...overrides,
  };
}

before(async () => {
  const rules = await readFile(new URL('../../firestore.demo.rules', import.meta.url), 'utf8');
  environment = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {rules, host: '127.0.0.1', port: Number(process.env.QA_RULES_TEST_PORT ?? 8085)},
  });
});

after(async () => environment.cleanup());

test('QA owner can create and update the existing officialForm field', async () => {
  const db = environment.authenticatedContext(OWNER).firestore();
  const ref = doc(db, `users/${OWNER}/constats/${CONSTAT}`);
  await assertSucceeds(setDoc(ref, draft()));
  await assertSucceeds(updateDoc(ref, {
    officialForm: {partyA: {signature: [{x: 1, y: 2}]}, partyB: {signature: []}},
    updatedAt: '2026-10-26T00:01:00.000Z',
  }));
});

test('QA outsider still cannot write another user officialForm', async () => {
  const db = environment.authenticatedContext('qa-outsider').firestore();
  const id = 'qa-outsider-constat';
  await assertFails(setDoc(doc(db, `users/${OWNER}/constats/${id}`), draft({id})));
});

function ownerConstat(id) {
  return doc(environment.authenticatedContext(OWNER).firestore(), `users/${OWNER}/constats/${id}`);
}

test('QA owner can create a draft with GPS and read both coordinates from the server', async () => {
  const id = 'gps-create';
  const ref = ownerConstat(id);
  await assertSucceeds(setDoc(ref, draft({id, ...GPS})));
  const saved = (await getDocFromServer(ref)).data();
  deepEqual({accidentLatitude: saved.accidentLatitude, accidentLongitude: saved.accidentLongitude}, GPS);
});

test('QA owner can create without GPS, then add, modify and remove the pair', async () => {
  const id = 'gps-update';
  const ref = ownerConstat(id);
  await assertSucceeds(setDoc(ref, draft({id})));
  await assertSucceeds(updateDoc(ref, {accidentLatitude: -90, accidentLongitude: 180}));
  await assertSucceeds(updateDoc(ref, {accidentLatitude: 90, accidentLongitude: -180}));
  await assertFails(updateDoc(ref, {accidentLatitude: deleteField()}));
  await assertSucceeds(updateDoc(ref, {accidentLatitude: deleteField(), accidentLongitude: deleteField()}));
});

test('QA owner can submit with GPS by creating or transitioning a draft', async () => {
  const directId = 'gps-submit-create';
  const draftId = 'gps-submit-update';
  const submitted = {status: 'submitted', ...GPS};
  await assertSucceeds(setDoc(ownerConstat(directId), draft({
    id: directId, ...submitted, clientRequestId: directId,
  })));
  const ref = ownerConstat(draftId);
  await assertSucceeds(setDoc(ref, draft({id: draftId})));
  await assertSucceeds(updateDoc(ref, {...submitted, clientRequestId: draftId}));
  equal((await getDocFromServer(ref)).data().status, 'submitted');
  await assertFails(updateDoc(ref, {accidentLatitude: 0}));
});

for (const [label, invalidGps] of Object.entries({
  'string latitude': {...GPS, accidentLatitude: '12.5'},
  'boolean longitude': {...GPS, accidentLongitude: true},
  'null pair': {accidentLatitude: null, accidentLongitude: null},
  'latitude below minimum': {...GPS, accidentLatitude: -90.01},
  'latitude above maximum': {...GPS, accidentLatitude: 90.01},
  'longitude below minimum': {...GPS, accidentLongitude: -180.01},
  'longitude above maximum': {...GPS, accidentLongitude: 180.01},
  'NaN latitude': {...GPS, accidentLatitude: NaN},
  'infinite longitude': {...GPS, accidentLongitude: Infinity},
  'latitude only': {accidentLatitude: 12.5},
  'longitude only': {accidentLongitude: -42.25},
})) {
  test(`QA rejects ${label} on draft creation, update and submission`, async () => {
    const id = `gps-invalid-${label.replaceAll(' ', '-')}`;
    const ref = ownerConstat(id);
    await assertFails(setDoc(ref, draft({id, ...invalidGps})));
    await assertFails(setDoc(ref, draft({id, ...invalidGps, status: 'submitted', clientRequestId: id})));
    await assertSucceeds(setDoc(ref, draft({id})));
    await assertFails(updateDoc(ref, invalidGps));
    await assertFails(updateDoc(ref, {...invalidGps, status: 'submitted', clientRequestId: id}));
  });
}

test('QA GPS writes preserve owner and field restrictions', async () => {
  const id = 'gps-restrictions';
  const ref = ownerConstat(id);
  const withUnexpected = {...GPS, gpsAccuracy: 3};
  await assertFails(setDoc(ref, draft({id, ...withUnexpected})));
  const path = `users/${OWNER}/constats/${id}`;
  const outsider = doc(environment.authenticatedContext('qa-outsider').firestore(), path);
  const anonymous = doc(environment.unauthenticatedContext().firestore(), path);
  await assertFails(setDoc(outsider, draft({id, ...GPS})));
  await assertFails(setDoc(anonymous, draft({id, ...GPS})));
  await assertSucceeds(setDoc(ref, draft({id})));
  await assertFails(updateDoc(outsider, GPS));
  await assertFails(updateDoc(anonymous, GPS));
  await assertFails(updateDoc(ref, withUnexpected));
  await assertFails(updateDoc(ref, {...withUnexpected, status: 'submitted', clientRequestId: id}));
});
