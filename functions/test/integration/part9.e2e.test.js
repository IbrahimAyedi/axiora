const {test, after} = require('node:test');
const assert = require('node:assert/strict');
const {initializeApp, deleteApp} = require('firebase-admin/app');
const {getAuth} = require('firebase-admin/auth');
const {getFirestore} = require('firebase-admin/firestore');
const {getStorage} = require('firebase-admin/storage');

// Explicit local-only guards: this suite must never contact a production project.
const project = 'demo-axiora-01';
assert.equal(process.env.GCLOUD_PROJECT, project);
assert.equal(process.env.FIRESTORE_EMULATOR_HOST, '127.0.0.1:8085');
assert.equal(process.env.FIREBASE_AUTH_EMULATOR_HOST, '127.0.0.1:9099');
assert.equal(process.env.FIREBASE_STORAGE_EMULATOR_HOST, '127.0.0.1:9199');
const bucketName = `${project}.appspot.com`;
const app = initializeApp({projectId: project, storageBucket: bucketName}, 'part9-e2e');
const db = getFirestore(app), auth = getAuth(app), bucket = getStorage(app).bucket();
after(() => deleteApp(app));
const bytes = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a5YkAAAAASUVORK5CYII=', 'base64');
async function identity(uid, role) {
  const email = `${uid}@example.test`, password = 'Synthetic-only-123!';
  try {await auth.deleteUser(uid);} catch (_) {}
  await auth.createUser({uid, email, password, emailVerified: true});
  await db.doc(`users/${uid}`).set({uid, role: role ?? 'user'});
  const response = await fetch('http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake',
    {method: 'POST', headers: {'content-type': 'application/json'}, body: JSON.stringify({email, password, returnSecureToken: true})});
  assert.ok(response.ok);
  const token = (await response.json()).idToken;
  if (role !== 'admin') return token;
  // Emulator-only claim-shape test; real TOTP issuance must be validated in staging.
  const [header, encodedPayload] = token.split('.');
  const payload = JSON.parse(Buffer.from(encodedPayload, 'base64url').toString('utf8'));
  payload.firebase = {...payload.firebase, sign_in_second_factor: 'totp'};
  return `${header}.${Buffer.from(JSON.stringify(payload)).toString('base64url')}.`;
}
async function call(name, data, token) {
  const response = await fetch(`http://127.0.0.1:5001/${project}/us-central1/${name}`, {
    method: 'POST', headers: {'content-type': 'application/json', ...(token ? {authorization: `Bearer ${token}`} : {})},
    body: JSON.stringify({data})});
  const body = await response.json(); return body.result ?? body.data ?? body;
}
async function until(read, predicate) {
  for (let i = 0; i < 100; i++) {
    const value = await read(); if (predicate(value)) return value;
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  assert.fail('Local trigger did not reach expected state');
}

test('Part 9 original survives durable upload, duplicate retry and trusted A/B/Admin lifecycle', async () => {
  const owner = 'p9-owner', partyB = 'p9-party-b', outsider = 'p9-outsider', admin = 'p9-admin';
  const ownerToken = await identity(owner), bToken = await identity(partyB);
  const outsiderToken = await identity(outsider), adminToken = await identity(admin, 'admin');
  const constatId = 'p9-durable', scanId = 'photo-1';
  const master = db.doc(`users/${owner}/constats/${constatId}`);
  await db.doc(`approved_constats/${constatId}`).delete();
  await db.doc('insurance_users/P9-TARGET').set({uid: partyB, active: true});
  await master.set({id: constatId, userId: owner, referenceNumber: 'P9-SYNTHETIC', status: 'draft',
    approvalStatus: 'none', photoScanIds: [scanId], supportingDocumentScanIds: [scanId], isAutoFilled: false,
    createdAt: '2026-09-16T00:00:00.000Z', updatedAt: '2026-09-16T00:00:00.000Z',
    clientRequestId: 'p9-stable-request', partyBTargetInsuranceSnapshot: {insuranceNumber: 'P9-TARGET'}});
  const payload = {constatId, scanId, base64: bytes.toString('base64'), label: 'Vehicle', source: 'gallery',
    extractedData: {damageDetected: true, costEstimation: {total: 123}}};
  const read = {ownerUid: owner, constatId, scanId};
  assert.equal((await call('uploadConstatEvidence', payload)).error.status, 'UNAUTHENTICATED');
  assert.ok((await call('uploadConstatEvidence', payload, outsiderToken)).error);
  const uploaded = await call('uploadConstatEvidence', payload, ownerToken);
  assert.equal(uploaded.userId, owner, JSON.stringify(uploaded.error));
  assert.equal(uploaded.evidence.storageProvider, 'firebase');
  assert.equal((await call('uploadConstatEvidence', payload, ownerToken)).evidence.storageKey, uploaded.evidence.storageKey);
  const [files] = await bucket.getFiles({prefix: `constat_evidence/v1/${owner}/${constatId}/`});
  assert.equal(files.length, 1);
  const [metadata] = await files[0].getMetadata();
  assert.equal(metadata.metadata?.firebaseStorageDownloadTokens, undefined);
  assert.equal((await call('readConstatEvidence', read, ownerToken)).base64, payload.base64);
  assert.equal((await call('readConstatEvidence', read, bToken)).error.status, 'PERMISSION_DENIED');
  assert.equal((await call('readConstatEvidence', read, adminToken)).error.status, 'PERMISSION_DENIED');
  assert.equal((await call('readConstatEvidence', read, outsiderToken)).error.status, 'PERMISSION_DENIED');
  // The storage rules deny even the owner direct access to the backend-only object path.
  for (const token of [null, ownerToken, bToken, outsiderToken]) {
    const direct = await fetch(`http://127.0.0.1:9199/v0/b/${bucketName}/o/${encodeURIComponent(uploaded.evidence.storageKey)}?alt=media`,
      {headers: token ? {authorization: `Bearer ${token}`} : {}});
    assert.ok([401, 403].includes(direct.status), `Direct storage unexpectedly returned ${direct.status}`);
  }
  await master.update({status: 'submitted', submittedAt: '2026-09-16T00:01:00.000Z'});
  await until(async () => (await master.get()).data(), (data) => data.approvalRequestedToUid === partyB);
  assert.equal((await call('readConstatEvidence', read, bToken)).base64, payload.base64);
  assert.equal((await call('readConstatEvidence', read, outsiderToken)).error.status, 'PERMISSION_DENIED');
  assert.equal((await call('uploadConstatEvidence', payload, ownerToken)).error.status, 'FAILED_PRECONDITION');
  await master.update({approvalStatus: 'accepted', partyBConfirmedByUid: partyB,
    partyBConfirmedAt: '2026-09-16T00:02:00.000Z', approvalRespondedAt: '2026-09-16T00:02:00.000Z'});
  const mirror = await until(async () => (await db.doc(`approved_constats/${constatId}`).get()).data(), (data) => !!data);
  assert.equal(mirror.photoScansSnapshot[0].evidence.storageKey, uploaded.evidence.storageKey);
  const [adminHeader, adminPayload] = adminToken.split('.');
  const passwordOnlyPayload = JSON.parse(Buffer.from(adminPayload, 'base64url').toString('utf8'));
  delete passwordOnlyPayload.firebase.sign_in_second_factor;
  const passwordOnlyToken = `${adminHeader}.${Buffer.from(JSON.stringify(passwordOnlyPayload)).toString('base64url')}.`;
  assert.equal((await call('readConstatEvidence', {...read, mfa: 'totp'}, passwordOnlyToken)).error.status, 'PERMISSION_DENIED');
  assert.equal((await call('readConstatEvidence', read, adminToken)).base64, payload.base64);
  await db.doc(`users/${admin}`).update({role: 'user'});
  assert.equal((await call('readConstatEvidence', read, adminToken)).error.status, 'PERMISSION_DENIED');
  const original = (await files[0].download())[0]; assert.deepEqual(original, bytes);
});

test('Part 9 handoff refuses transient-only photo references', async () => {
  const owner = 'p9-owner', id = 'p9-transient';
  const ref = db.doc(`users/${owner}/constats/${id}`);
  await ref.set({id, userId: owner, referenceNumber: 'P9-TRANSIENT', status: 'submitted', approvalStatus: 'none',
    photoScanIds: ['missing-original'], supportingDocumentScanIds: [], isAutoFilled: false,
    createdAt: '2026-09-16T00:00:00.000Z', updatedAt: '2026-09-16T00:00:00.000Z',
    clientRequestId: id, partyBTargetInsuranceSnapshot: {insuranceNumber: 'P9-TARGET'}});
  await new Promise((resolve) => setTimeout(resolve, 1000));
  assert.equal((await ref.get()).data().approvalRequestedToUid, undefined);
});

test('Part 9 correction appends evidence under frozen rules and exact request authorization', async () => {
  const owner = 'p9-correction-owner', partyB = 'p9-correction-b';
  const token = await identity(owner), bToken = await identity(partyB);
  const constatId = 'p9-correction', scanId = 'original', requestId = 'active-request';
  const master = db.doc(`users/${owner}/constats/${constatId}`);
  await master.set({id: constatId, userId: owner, status: 'draft', approvalStatus: 'none',
    photoScanIds: [scanId], createdAt: '2026-09-16', updatedAt: '2026-09-16', clientRequestId: constatId});
  const payload = {constatId, scanId, base64: bytes.toString('base64')};
  const first = await call('uploadConstatEvidence', payload, token);
  assert.ok(first.evidence);
  await master.update({status: 'submitted', approvalStatus: 'correction', approvalRequestedToUid: partyB,
    partyBCorrectionRequests: [{id: requestId, requestedByUid: partyB, requestedAt: '2026-09-16', reason: 'More detail'}]});
  const url = `http://127.0.0.1:8085/v1/projects/${project}/databases/(default)/documents/users/${owner}/constats/${constatId}`;
  const update = await fetch(`${url}?updateMask.fieldPaths=photoScanIds&updateMask.fieldPaths=updatedAt`, {
    method: 'PATCH', headers: {authorization: `Bearer ${token}`, 'content-type': 'application/json'},
    body: JSON.stringify({fields: {photoScanIds: {arrayValue: {values: [scanId, 'detail'].map((id) => ({stringValue: id}))}},
      updatedAt: {stringValue: '2026-09-16T00:01:00Z'}}})});
  assert.equal(update.status, 200, 'Frozen rules must permit the legitimate correction photo update');
  const next = {...payload, scanId: 'detail', correctionRequestId: requestId};
  assert.equal((await call('uploadConstatEvidence', {...next, correctionRequestId: 'stale'}, token)).error.status, 'FAILED_PRECONDITION');
  assert.ok((await call('uploadConstatEvidence', next, bToken)).error);
  const uploaded = await call('uploadConstatEvidence', next, token);
  assert.ok(uploaded.evidence, JSON.stringify(uploaded.error));
  assert.equal((await call('uploadConstatEvidence', next, token)).evidence.storageKey, uploaded.evidence.storageKey);
  assert.equal((await call('readConstatEvidence', {ownerUid: owner, constatId, scanId: 'detail'}, bToken)).base64, payload.base64);
  assert.deepEqual((await master.get()).data().photoScansSnapshot[0], first);
  const [files] = await bucket.getFiles({prefix: `constat_evidence/v1/${owner}/${constatId}/`});
  assert.equal(files.length, 2);
  await master.update({approvalStatus: 'pending'});
  assert.equal((await call('uploadConstatEvidence', next, token)).error.status, 'FAILED_PRECONDITION');
});
