const {randomBytes} = require('node:crypto');
const assert = require('node:assert/strict');
const {createRequire} = require('node:module');
const {resolve} = require('node:path');
const {spawnSync} = require('node:child_process');
const fromFunctions = createRequire(resolve(__dirname, '../functions/package.json'));
const {initializeApp, deleteApp} = fromFunctions('firebase-admin/app');
const {getAuth} = fromFunctions('firebase-admin/auth');

async function main() {
  assert.equal(process.env.GCLOUD_PROJECT, 'demo-axiora-01');
  assert.equal(process.env.FIREBASE_AUTH_EMULATOR_HOST, '127.0.0.1:9099');
  const app = initializeApp({projectId: 'demo-axiora-01'}, 'python-smoke');
  const createdUids = [];
  try {
    const tokens = {};
    for (const verified of [true, false]) {
      const uid = `python-${verified}-${process.pid}-${Date.now()}`;
      const email = `${uid}@example.test`, password = randomBytes(24).toString('base64url');
      await getAuth(app).createUser({uid, email, password, emailVerified: verified});
      createdUids.push(uid);
      const response = await fetch('http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake', {
        method: 'POST', headers: {'content-type': 'application/json'}, body: JSON.stringify({email, password, returnSecureToken: true}),
      });
      assert.ok(response.ok);
      tokens[verified ? 'AXIORA_SMOKE_VERIFIED_TOKEN' : 'AXIORA_SMOKE_UNVERIFIED_TOKEN'] = (await response.json()).idToken;
    }
    for (const [service, project] of [['ocr', 'document_ai'], ['yolo', 'damage_ai']]) {
      const result = spawnSync(resolve(__dirname, '..', project, '.venv/Scripts/python.exe'),
        [resolve(__dirname, 'python_auth_smoke.py'), service], {
          env: {...process.env, ...tokens}, encoding: 'utf8', timeout: 60000,
        });
      // Tokens are passed only via child environment and never printed.
      process.stdout.write(result.stdout ?? '');
      process.stderr.write(result.stderr ?? '');
      assert.equal(result.status, 0, `${service} auth smoke failed`);
    }
  } finally {
    for (const uid of createdUids) await getAuth(app).deleteUser(uid);
    await deleteApp(app);
  }
}
main().catch((error) => {console.error(error.message); process.exitCode = 1;});
