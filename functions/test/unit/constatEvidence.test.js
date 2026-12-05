const {test} = require('node:test');
const assert = require('node:assert/strict');
const {createHash} = require('node:crypto');
const {uploadEvidence, readEvidence, evidenceKey, validEvidence, hasDurablePhotos,
  imageContentType, MAX_EVIDENCE_BYTES} = require('../../lib/services/constatEvidence.js');

// Synthetic PNG; no protected or user image is used.
const image = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a5YkAAAAASUVORK5CYII=', 'base64');
const masterPath = 'users/owner/constats/constat';
const input = {constatId: 'constat', scanId: 'front', base64: image.toString('base64'), source: 'gallery', label: 'Vehicle'};
const readInput = {ownerUid: 'owner', constatId: 'constat', scanId: 'front'};

function setup() {
  const docs = new Map([[masterPath, {id: 'constat', userId: 'owner', status: 'draft',
    photoScanIds: ['front', 'close'], approvalStatus: 'none'}]]);
  let failCommit = false;
  const ref = (path) => ({path, get: async () => ({data: () => structuredClone(docs.get(path))})});
  const db = {doc: ref, runTransaction: async (action) => {
    const writes = [];
    const result = await action({get: async (r) => r.get(),
      update: (r, value) => writes.push([r.path, {...docs.get(r.path), ...value}]),
      set: (r, value) => writes.push([r.path, {...docs.get(r.path), ...value}])});
    if (failCommit) throw new Error('synthetic transaction unavailable');
    for (const [path, value] of writes) docs.set(path, structuredClone(value));
    return result;
  }};
  const objects = new Map();
  let writes = 0, reads = 0;
  const store = {putImmutable: async (key, bytes, metadata) => {
    const existing = objects.get(key);
    if (existing && !existing.bytes.equals(bytes)) throw Object.assign(new Error('conflict'), {code: 'already-exists'});
    if (!existing) { objects.set(key, {bytes: Buffer.from(bytes), metadata}); writes++; }
  }, read: async (key) => { reads++; return objects.get(key).bytes; }};
  return {db, store, docs, objects, master: () => docs.get(masterPath),
    failCommit: (value) => {failCommit = value;}, writes: () => writes, reads: () => reads};
}

test('upload persists an original and trusted scan/snapshot without URLs', async () => {
  const s = setup();
  const scan = await uploadEvidence(s.db, s.store, 'owner', {...input, ownerUid: 'forged', fileUrl: 'https://untrusted.invalid'});
  assert.equal(scan.userId, 'owner');
  assert.equal(scan.fileUrl, undefined);
  assert.equal(scan.evidence.sha256, createHash('sha256').update(image).digest('hex'));
  assert.ok(validEvidence(scan.evidence, 'owner', 'constat', 'front'));
  assert.equal(s.master().photoScansSnapshot.length, 1);
  assert.equal(s.docs.get('users/owner/scans/front').id, 'front');
});
test('same scan retry has one immutable object and one logical snapshot', async () => {
  const s = setup();
  const first = await uploadEvidence(s.db, s.store, 'owner', input);
  assert.deepEqual(await uploadEvidence(s.db, s.store, 'owner', input), first);
  assert.equal(s.writes(), 1);
  assert.equal(s.master().photoScansSnapshot.length, 1);
});
test('storage success followed by Firestore failure is recoverable on same ID', async () => {
  const s = setup(); s.failCommit(true);
  await assert.rejects(uploadEvidence(s.db, s.store, 'owner', input));
  assert.equal(s.objects.size, 1); assert.equal(s.master().photoScansSnapshot, undefined);
  s.failCommit(false); await uploadEvidence(s.db, s.store, 'owner', input);
  assert.equal(s.writes(), 1); assert.equal(s.master().photoScansSnapshot.length, 1);
});
test('storage failure does not create Firestore media metadata', async () => {
  const s = setup(); s.store.putImmutable = async () => {throw new Error('unavailable');};
  await assert.rejects(uploadEvidence(s.db, s.store, 'owner', input));
  assert.equal(s.master().photoScansSnapshot, undefined);
});
test('a replacement image cannot overwrite an existing scan original', async () => {
  const s = setup(); await uploadEvidence(s.db, s.store, 'owner', input);
  await assert.rejects(uploadEvidence(s.db, s.store, 'owner', {...input, base64: Buffer.concat([image, Buffer.from('changed')]).toString('base64')}));
  assert.equal(s.writes(), 1);
});
test('ordering follows master photo IDs, independent of upload order', async () => {
  const s = setup();
  await uploadEvidence(s.db, s.store, 'owner', {...input, scanId: 'close'});
  await uploadEvidence(s.db, s.store, 'owner', input);
  assert.deepEqual(s.master().photoScansSnapshot.map((scan) => scan.id), ['front', 'close']);
  assert.equal(hasDurablePhotos(s.master(), 'owner', 'constat'), true);
});
test('damage/cost details survive while transient image URLs are discarded', async () => {
  const s = setup();
  const scan = await uploadEvidence(s.db, s.store, 'owner', {...input, extractedData: {
    damageDetected: true, totalDetections: 1, results: [{detections: [{label: 'dent'}], annotatedImageUrl: 'http://transient.invalid'}],
    costEstimation: {total: 123}, rawText: 'not copied', fileUrl: 'not copied',
  }});
  assert.equal(scan.extractedData.damageDetected, true);
  assert.equal(scan.extractedData.results[0].detections[0].label, 'dent');
  assert.equal(scan.extractedData.costEstimation.total, 123);
  assert.equal(scan.extractedData.results[0].annotatedImageUrl, undefined);
  assert.equal(scan.extractedData.rawText, undefined);
});
for (const uid of [undefined, 'stranger', 'party-b']) test(`upload denies ${uid ?? 'anonymous'} before storage`, async () => {
  const s = setup(); await assert.rejects(uploadEvidence(s.db, s.store, uid, input)); assert.equal(s.writes(), 0);
});
for (const patch of [{scanId: '../escape'}, {constatId: 'other'}, {scanId: 'unlinked'},
  {base64: 'not base64!'}, {base64: Buffer.from('<svg/>').toString('base64')}, {base64: ''}]) {
  test(`invalid upload ${JSON.stringify(patch)} has no side effect`, async () => {
    const s = setup(); await assert.rejects(uploadEvidence(s.db, s.store, 'owner', {...input, ...patch}));
    assert.equal(s.writes(), 0);
  });
}
test('max-sized original does not exhaust a regexp stack; oversized is denied', async () => {
  const s = setup(); const large = Buffer.alloc(MAX_EVIDENCE_BYTES); image.copy(large);
  await uploadEvidence(s.db, s.store, 'owner', {...input, base64: large.toString('base64')});
  await assert.rejects(uploadEvidence(s.db, s.store, 'owner', {...input, base64: Buffer.alloc(MAX_EVIDENCE_BYTES + 1).toString('base64')}));
});
test('submitted records reject new original uploads', async () => {
  const s = setup(); s.master().status = 'submitted';
  await assert.rejects(uploadEvidence(s.db, s.store, 'owner', input)); assert.equal(s.writes(), 0);
});
test('submission during upload cannot attach a new snapshot', async () => {
  const s = setup(); const put = s.store.putImmutable;
  s.store.putImmutable = async (...args) => {await put(...args); s.master().status = 'submitted';};
  await assert.rejects(uploadEvidence(s.db, s.store, 'owner', input));
  assert.equal(s.master().photoScansSnapshot, undefined);
});
function correction(s) {
  Object.assign(s.master(), {status: 'submitted', approvalStatus: 'correction', approvalRequestedToUid: 'party-b',
    partyBCorrectionRequests: [{id: 'request-1', requestedByUid: 'party-b', requestedAt: '2026-09-16', reason: 'More detail'}]});
}
test('active correction appends immutable evidence with same-ID retry', async () => {
  const s = setup(); const first = await uploadEvidence(s.db, s.store, 'owner', input);
  correction(s);
  const next = {...input, scanId: 'close', correctionRequestId: 'request-1'};
  await uploadEvidence(s.db, s.store, 'owner', next);
  await uploadEvidence(s.db, s.store, 'owner', next);
  assert.deepEqual(s.master().photoScansSnapshot[0], first);
  assert.equal(s.master().photoScansSnapshot.length, 2); assert.equal(s.writes(), 2);
});
for (const invalid of ['missing', 'wrong-id', 'resolved', 'pending', 'wrong-party', 'two-active']) {
  test(`correction upload rejects ${invalid} before storage`, async () => {
    const s = setup(); correction(s);
    const payload = {...input, correctionRequestId: 'request-1'};
    if (invalid === 'missing') delete payload.correctionRequestId;
    if (invalid === 'wrong-id') payload.correctionRequestId = 'stale';
    if (invalid === 'resolved') s.master().partyBCorrectionRequests[0].resolvedAt = '2026-09-16';
    if (invalid === 'pending') s.master().approvalStatus = 'pending';
    if (invalid === 'wrong-party') s.master().partyBCorrectionRequests[0].requestedByUid = 'outsider';
    if (invalid === 'two-active') s.master().partyBCorrectionRequests.unshift({id: 'older'});
    await assert.rejects(uploadEvidence(s.db, s.store, 'owner', payload)); assert.equal(s.writes(), 0);
  });
}
test('correction resolved during upload cannot attach a new snapshot', async () => {
  const s = setup(); correction(s); const put = s.store.putImmutable;
  s.store.putImmutable = async (...args) => {await put(...args); s.master().approvalStatus = 'pending';};
  await assert.rejects(uploadEvidence(s.db, s.store, 'owner', {...input, correctionRequestId: 'request-1'}));
  assert.equal(s.master().photoScansSnapshot, undefined);
});
test('owner can reload durable bytes in draft and submitted states', async () => {
  const s = setup(); await uploadEvidence(s.db, s.store, 'owner', input);
  for (const status of ['draft', 'submitted']) {
    s.master().status = status;
    assert.equal((await readEvidence(s.db, s.store, 'owner', readInput)).base64, input.base64);
  }
});
test('only the explicitly assigned Party B can read submitted evidence', async () => {
  const s = setup(); await uploadEvidence(s.db, s.store, 'owner', input);
  s.master().approvalRequestedToUid = 'party-b';
  await assert.rejects(readEvidence(s.db, s.store, 'party-b', readInput));
  s.master().status = 'submitted';
  assert.equal((await readEvidence(s.db, s.store, 'party-b', readInput)).base64, input.base64);
  await assert.rejects(readEvidence(s.db, s.store, 'stranger', readInput));
  s.master().approvalRequestedToUid = 'new-party-b';
  await assert.rejects(readEvidence(s.db, s.store, 'party-b', readInput));
  assert.equal(s.reads(), 1);
});
test('Admin requires admin role and matching approved workflow mirror', async () => {
  const s = setup(); await uploadEvidence(s.db, s.store, 'owner', input);
  s.master().status = 'submitted'; s.master().approvalStatus = 'accepted';
  s.docs.set('users/admin', {role: 'admin'});
  await assert.rejects(readEvidence(s.db, s.store, 'admin', readInput));
  s.docs.set('approved_constats/constat', {ownerUid: 'owner', sourceMasterPath: masterPath});
  await assert.rejects(readEvidence(s.db, s.store, 'admin', readInput));
  assert.equal((await readEvidence(s.db, s.store, 'admin', readInput, true)).base64, input.base64);
  s.docs.set('users/admin', {role: 'user'});
  await assert.rejects(readEvidence(s.db, s.store, 'admin', readInput, true));
});
test('Expert role alone conveys no evidence access', async () => {
  const s = setup(); await uploadEvidence(s.db, s.store, 'owner', input); s.docs.set('users/expert', {role: 'expert'});
  await assert.rejects(readEvidence(s.db, s.store, 'expert', readInput)); assert.equal(s.reads(), 0);
});
test('forged storage key and corrupt metadata are denied before reading bytes', async () => {
  const s = setup(); await uploadEvidence(s.db, s.store, 'owner', input);
  s.master().photoScansSnapshot[0].evidence.storageKey = evidenceKey('other', 'constat', 'front');
  await assert.rejects(readEvidence(s.db, s.store, 'owner', readInput)); assert.equal(s.reads(), 0);
});
test('legacy records remain data-readable but cannot claim durable evidence', () => {
  const s = setup(); assert.equal(hasDurablePhotos(s.master(), 'owner', 'constat'), false);
  assert.equal(hasDurablePhotos({...s.master(), photoScanIds: []}, 'owner', 'constat'), true);
});
test('supported image signatures are explicit; active formats are denied', () => {
  assert.equal(imageContentType(image), 'image/png');
  assert.equal(imageContentType(Buffer.from([255, 216, 255])), 'image/jpeg');
  assert.equal(imageContentType(Buffer.from('RIFF1234WEBP')), 'image/webp');
  assert.throws(() => imageContentType(Buffer.from('<svg/>')));
});
