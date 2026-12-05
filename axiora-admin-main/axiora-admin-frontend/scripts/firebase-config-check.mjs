// Firebase web-config drift check (public client configuration only; no secrets).
//
// Compares the `web` FirebaseOptions block of the canonical Flutter project against
// environment.ts and environment.prod.ts. Fails on any drift, including the
// apiKey typo ("..._rDMska4" vs "..._rvrDMska4") found by the independent review.
//
//   npm run test:config
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const canonicalPath = resolve(
  root,
  process.env.AXIORA_CANONICAL_FIREBASE_OPTIONS ??
    '../../lib/firebase_options.dart',
);
const FIELDS = ['apiKey', 'authDomain', 'projectId', 'storageBucket', 'messagingSenderId', 'appId'];

export function readFields(source, blockPattern) {
  const block = source.match(blockPattern)?.[1];
  assert.ok(block, 'Firebase config block not found');
  return Object.fromEntries(
    FIELDS.map((field) => {
      const value = block.match(new RegExp(`${field}\\s*:\\s*'([^']*)'`))?.[1];
      assert.ok(value, `missing ${field}`);
      return [field, value];
    }),
  );
}

export function drift(expected, actual) {
  return FIELDS.filter((field) => expected[field] !== actual[field]);
}

const dart = (source) => readFields(source, /static const FirebaseOptions web = FirebaseOptions\(([\s\S]*?)\);/);
const env = (source) => readFields(source, /firebase:\s*\{([\s\S]*?)\}/);

assert.ok(existsSync(canonicalPath), `canonical firebase_options.dart not found: ${canonicalPath}`);
const expected = dart(readFileSync(canonicalPath, 'utf8'));
const devSource = readFileSync(resolve(root, 'src/environments/environment.ts'), 'utf8');
const prodSource = readFileSync(resolve(root, 'src/environments/environment.prod.ts'), 'utf8');

assert.equal(expected.projectId, 'axiora-01', 'canonical project must be axiora-01');
assert.deepEqual(drift(expected, env(prodSource)), [], 'environment.prod.ts drifted from canonical');
assert.deepEqual(drift(expected, env(devSource)), [], 'environment.ts drifted from canonical');
console.log('PASS production and development Firebase web config match canonical');

// Environment separation: production must never enable emulators; dev must use the demo project.
assert.match(prodSource, /emulators:\s*\{\s*enabled:\s*false/);
assert.match(devSource, /emulators:\s*\{\s*enabled:\s*true/);
assert.match(devSource, /projectId:\s*'demo-axiora-01'/);
console.log('PASS emulator separation (prod disabled, dev uses demo project)');

// Self-test: the detector must catch a changed API key for the current project.
const typo = prodSource.replace(expected.apiKey, `${expected.apiKey}x`);
assert.notEqual(typo, prodSource, 'self-test mutation did not apply');
assert.deepEqual(drift(expected, env(typo)), ['apiKey'], 'drift detector missed the apiKey change');
console.log('PASS drift detector catches an API key change');
