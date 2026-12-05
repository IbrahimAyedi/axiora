// Intentionally blocked before imports, credential decryption or transcript writes.
throw new Error('BLOCKED: historical fixtures are not an isolated SQL test environment');
// Execute new endpoints tests against the existing, identity-verified cluster
import assert from 'node:assert/strict';
import { readFile, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { sandbox, approval } from './safety.mjs';

assert.deepEqual(process.argv.slice(2), ['--execute-isolated']);

const env = { ...process.env };
for (const key of Object.keys(env)) {
  if (/^PG/i.test(key) || key === 'DATABASE_URL' || key.startsWith('AXIORA_IT_')) delete env[key];
}

const decrypted = spawnSync('powershell.exe', [
  '-NoProfile', '-NonInteractive', '-Command',
  '$s=ConvertTo-SecureString ([Console]::In.ReadToEnd().Trim()); [System.Net.NetworkCredential]::new("",$s).Password'
], {
  input: await readFile(resolve(sandbox, 'credentials.dpapi'), 'utf8'),
  encoding: 'utf8',
  windowsHide: true,
  env
});

assert.equal(decrypted.status, 0, 'Local DPAPI credential access failed');
const credentials = JSON.parse(decrypted.stdout);

const result = spawnSync(process.execPath, ['scripts/integration/new-endpoints.mjs', '--execute-isolated'], {
  cwd: resolve(sandbox, '../../backend'),
  windowsHide: true,
  encoding: 'utf8',
  timeout: 120000,
  maxBuffer: 1024 * 1024,
  env: {
    ...env,
    AXIORA_IT_APPROVAL: approval,
    AXIORA_IT_OPERATOR_PASSWORD: credentials.operator,
    AXIORA_IT_APP_PASSWORD: credentials.app,
    AXIORA_IT_AUTH_PASSWORD: credentials.auth
  }
});

await writeFile(
  resolve(sandbox, `new-endpoints-consolidated-${randomUUID()}.txt`),
  result.stdout + result.stderr,
  { flag: 'wx' }
);

process.stdout.write(result.stdout);
process.stderr.write(result.stderr);
process.exitCode = result.status === 0 ? 0 : 1;
