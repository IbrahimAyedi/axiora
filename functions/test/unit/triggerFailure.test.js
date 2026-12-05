const {test} = require('node:test');
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {resolve} = require('node:path');
const {createRequire} = require('node:module');
const {runInNewContext} = require('node:vm');

// Execute the compiled production handlers; replace only Firebase I/O.
function load(name, db) {
  const filename = resolve(__dirname, `../../lib/triggers/${name}.js`);
  const nativeRequire = createRequire(filename);
  const logs = [];
  const exports = {};
  runInNewContext(readFileSync(filename, 'utf8'), {
    exports,
    require: (id) => id === 'firebase-functions/v2/firestore'
      ? {onDocumentWritten: (options, handler) => ({options, handler})}
      : id === 'firebase-admin/firestore' ? {getFirestore: () => db} : nativeRequire(id),
    console: Object.fromEntries(['log', 'warn', 'error'].map((level) => [level, (...args) => logs.push(args.join(' '))])),
  }, {filename});
  return {...exports[name], logs};
}

const submitted = {id: 'case', userId: 'a', status: 'submitted', approvalStatus: 'none',
  photoScanIds: [], partyBTargetInsuranceSnapshot: {insuranceNumber: 'SYNTHETIC12345'}};
const accepted = {...submitted, approvalStatus: 'accepted', approvalRequestedToUid: 'b', partyBConfirmedByUid: 'b'};
const snapshot = (value) => ({exists: true, data: () => value});

for (const name of ['onConstatSubmitted', 'onConstatAccepted']) {
  test(`${name} propagates transient failure for delivery retry without logging payload`, async () => {
    const failure = new Error('synthetic confidential database path');
    const trigger = load(name, {runTransaction: async () => {throw failure;}});
    await assert.rejects(trigger.handler({params: {ownerUid: 'a', constatId: 'case'},
      data: {before: snapshot(submitted), after: snapshot(name === 'onConstatSubmitted' ? submitted : accepted)}}),
    (error) => error === failure);
    assert.equal(trigger.options.retry, true);
    assert.ok(!trigger.logs.join('\n').includes(failure.message));
  });
}

test('unassignable target does not log its insurance number', async () => {
  const ref = (path) => ({path, collection: (name) => ref(`${path}/${name}`), doc: (id) => ref(`${path}/${id}`)});
  const trigger = load('onConstatSubmitted', {
    collection: (name) => ref(name),
    runTransaction: (action) => action({get: async (r) =>
      r.path === 'users/a/constats/case' ? snapshot(submitted) : {exists: false, data: () => undefined}}),
  });
  await trigger.handler({params: {ownerUid: 'a', constatId: 'case'}, data: {after: snapshot(submitted)}});
  assert.ok(trigger.logs.some((line) => line.includes('mapping-missing')));
  assert.ok(!trigger.logs.join('\n').includes('SYNTHETIC12345'));
});
