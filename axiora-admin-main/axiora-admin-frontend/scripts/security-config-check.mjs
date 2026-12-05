import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const hosting = JSON.parse(readFileSync(resolve(root, 'firebase.json'), 'utf8')).hosting;
const globalHeaders = Object.fromEntries(
  hosting.headers
    .find((entry) => entry.source === '**')
    .headers.map((header) => [header.key, header.value]),
);

for (const required of [
  'Content-Security-Policy',
  'X-Content-Type-Options',
  'X-Frame-Options',
  'Referrer-Policy',
  'Permissions-Policy',
  'Strict-Transport-Security',
]) {
  assert.ok(globalHeaders[required], `missing security header: ${required}`);
}

const csp = globalHeaders['Content-Security-Policy'];
assert.match(csp, /frame-ancestors 'none'/);
assert.match(csp, /object-src 'none'/);
assert.match(csp, /script-src 'self'(?:;|$)/);
assert.doesNotMatch(csp, /script-src[^;]*'unsafe-(?:inline|eval)'/);
assert.match(csp, /https:\/\/\*\.googleapis\.com/);
assert.match(csp, /https:\/\/\*\.cloudfunctions\.net/);
console.log('PASS Firebase Hosting security headers and constrained CSP');

const productionSource = readFileSync(
  resolve(root, 'src/environments/environment.prod.ts'),
  'utf8',
);
assert.match(productionSource, /production:\s*true/);
assert.match(productionSource, /emulators:\s*\{\s*enabled:\s*false/);
console.log('PASS production source disables emulators');

const bundleRoot = resolve(root, hosting.public);
assert.ok(existsSync(bundleRoot), 'production bundle not found; run npm run build first');
const bundleFiles = readdirSync(bundleRoot, { recursive: true }).filter(
  (path) => typeof path === 'string' && /\.(?:html|js|css|json|txt)$/i.test(path),
);
const bundle = bundleFiles
  .map((path) => readFileSync(resolve(bundleRoot, path), 'utf8'))
  .join('\n');

for (const [label, pattern] of [
  ['Auth emulator port', /127\.0\.0\.1:9099|localhost:9099/],
  ['Firestore emulator port', /127\.0\.0\.1:8085|localhost:8085/],
  ['Functions emulator port', /127\.0\.0\.1:5001|localhost:5001/],
  ['legacy Flask endpoint', /localhost:5000|\/api\/auth\/login/],
  ['emulator credential', /EmulatorOnly!234/],
  ['private key material', /BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY/],
  ['service-account material', /\"private_key\"\s*:|\"client_email\"\s*:/],
]) {
  assert.doesNotMatch(bundle, pattern, `${label} leaked into production bundle`);
}
console.log(
  'PASS production bundle excludes emulator, legacy, credential, and private-key material',
);
