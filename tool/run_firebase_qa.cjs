const assert = require('node:assert/strict');
const {spawnSync} = require('node:child_process');
const {mkdirSync, readFileSync, writeFileSync} = require('node:fs');
const {createRequire} = require('node:module');
const {resolve} = require('node:path');

const root = resolve(__dirname, '..');
const project = 'demo-axiora-01';
const strictAuthorization = process.argv.includes('--strict');
const output = resolve(root, 'build/firebase-migration');
mkdirSync(output, {recursive: true});
const results = [];

async function main() {
  assert.equal(process.env.GCLOUD_PROJECT, project);
  for (const [key, value] of Object.entries({
    FIREBASE_AUTH_EMULATOR_HOST: '127.0.0.1:9099',
    FIRESTORE_EMULATOR_HOST: '127.0.0.1:8085',
    FIREBASE_STORAGE_EMULATOR_HOST: '127.0.0.1:9199',
  })) assert.equal(process.env[key], value, `${key} must target the local QA emulator`);

  const hubResponse = await fetch('http://127.0.0.1:4400/emulators');
  assert.equal(hubResponse.ok, true);
  const hub = await hubResponse.json();
  for (const name of ['auth', 'firestore', 'functions', 'storage']) assert.ok(hub[name], `${name} missing`);
  results.push({name: 'emulator discovery', pass: true, project, emulators: hub});

  // Verify the real exported callable exists in this namespace and fails closed.
  const callable = await fetch(`http://127.0.0.1:5001/${project}/us-central1/registerUser`, {
    method: 'POST', headers: {'content-type': 'application/json'}, body: JSON.stringify({data: {}}),
  });
  assert.equal(callable.status, 401);
  assert.equal((await callable.json()).error.status, 'UNAUTHENTICATED');
  results.push({name: 'registerUser namespace/auth guard', pass: true});

  const suites = [
    ...(strictAuthorization ? [
      ['Functions integration', resolve(root, 'functions'), ['--test', '--test-concurrency=1', 'test/integration/part5.e2e.test.js', 'test/integration/part9.e2e.test.js']],
    ] : []),
    ['Firestore and Storage rules', resolve(root, 'firestore_rules_tests'), ['--test', '--test-concurrency=1', 'test/firestore.rules.test.mjs', 'test/storage.rules.test.mjs']],
    ...(strictAuthorization ? [] : ['auth', 'queue', 'evidence', 'admin-decision', 'insurance-change', 'user-directory', 'admin-notification', 'admin-dashboard'])
      .map(name => [`Admin emulator ${name}`, resolve(root, 'axiora-admin-main/axiora-admin-frontend'), [`scripts/emulator-${name}-check.mjs`]]),
  ];
  for (const [name, cwd, args] of suites) {
    if (name === 'Admin emulator auth') {
      // The rules suite deliberately verifies strict production rules. Restore
      // the launcher's existing isolated QA rules before password-only Admin QA.
      const fromRulesTests = createRequire(resolve(root, 'firestore_rules_tests/package.json'));
      const {initializeTestEnvironment} = fromRulesTests('@firebase/rules-unit-testing');
      const config = JSON.parse(readFileSync(resolve(root, 'firebase.qa.json'), 'utf8'));
      const environment = await initializeTestEnvironment({
        projectId: project,
        firestore: {host: '127.0.0.1', port: 8085, rules: readFileSync(resolve(root, config.firestore.rules), 'utf8')},
      });
      await environment.cleanup();
    }
    console.log(`QA_SUITE_START ${name}`);
    const run = spawnSync(process.execPath, args, {cwd, env: process.env, encoding: 'utf8', timeout: 300000});
    const log = `${run.stdout ?? ''}${run.stderr ?? ''}${run.error ? `\n${run.error.message}` : ''}`;
    writeFileSync(resolve(output, `${name.replace(/[^a-z0-9]+/gi, '_')}.log`), log);
    process.stdout.write(log);
    results.push({name, pass: run.status === 0, exitCode: run.status});
    console.log(`QA_SUITE_END ${name}: ${run.status === 0 ? 'PASS' : 'FAIL'}`);
  }
  if (results.some(result => !result.pass)) process.exitCode = 1;
}
main().catch(error => {
  results.push({name: 'QA runner', pass: false, error: error.message});
  console.error(error.message);
  process.exitCode = 1;
}).finally(() => writeFileSync(resolve(output, strictAuthorization ? 'strict-qa-results.json' : 'qa-results.json'), JSON.stringify(results, null, 2)));
