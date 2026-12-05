import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// Establish the same synthetic callable-backed fixture and authorization checks first.
await import('./emulator-evidence-check.mjs');

const browserPath = process.env.AXIORA_BROWSER_PATH;
if (!browserPath) throw new Error('AXIORA_BROWSER_PATH is required');
const projectId = 'demo-axiora-01',
  baseUrl = 'http://127.0.0.1:4200',
  debuggerPort = 9225;
const profileDirectory = mkdtempSync(join(tmpdir(), 'axiora-evidence-browser-'));
const sleep = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

function encode(value) {
  if (value === null) return { nullValue: null };
  if (Array.isArray(value)) return { arrayValue: { values: value.map(encode) } };
  if (typeof value === 'object')
    return {
      mapValue: {
        fields: Object.fromEntries(Object.entries(value).map(([key, item]) => [key, encode(item)])),
      },
    };
  if (typeof value === 'number') return { integerValue: String(value) };
  if (typeof value === 'boolean') return { booleanValue: value };
  return { stringValue: value };
}

async function seed(path, fields) {
  const response = await fetch(
    `http://127.0.0.1:8085/v1/projects/${projectId}/databases/(default)/documents/${path}`,
    {
      method: 'PATCH',
      headers: { 'content-type': 'application/json', authorization: 'Bearer owner' },
      body: JSON.stringify({
        fields: Object.fromEntries(
          Object.entries(fields).map(([key, value]) => [key, encode(value)]),
        ),
      }),
    },
  );
  assert.equal(response.ok, true, `browser fixture seed failed: ${await response.text()}`);
}

const missingId = 'step3-missing',
  missingOwner = 'step3-missing-owner',
  missingScan = 'missing-photo';
const missingPath = `users/${missingOwner}/constats/${missingId}`;
const missingEvidence = {
  id: missingScan,
  userId: missingOwner,
  scanType: 'vehicle_photo',
  status: 'completed',
  source: 'camera',
  extractedData: { label: 'Preuve indisponible' },
  evidence: {
    version: 1,
    constatId: missingId,
    storageProvider: 'firebase',
    storageKey: `constat_evidence/v1/${missingOwner}/${missingId}/${missingScan}/original`,
    contentType: 'image/png',
    sha256: 'a'.repeat(64),
    byteLength: 68,
  },
};
const missingMaster = {
  id: missingId,
  userId: missingOwner,
  referenceNumber: 'STEP3-MISSING',
  status: 'submitted',
  approvalStatus: 'accepted',
  approvalRequestedToUid: 'assigned-party-b',
  partyBConfirmedByUid: 'assigned-party-b',
  photoScanIds: [missingScan],
  supportingDocumentScanIds: [],
  photoScansSnapshot: [missingEvidence],
  createdAt: '2026-10-08T11:00:00.000Z',
  updatedAt: '2026-10-08T11:01:00.000Z',
};
await seed(missingPath, missingMaster);
await seed(`approved_constats/${missingId}`, {
  ...missingMaster,
  ownerUid: missingOwner,
  sourceMasterPath: missingPath,
  mirroredAt: '2026-10-08T11:02:00.000Z',
  backendSchemaVersion: 1,
});

const chrome = spawn(
  browserPath,
  [
    '--headless=new',
    `--remote-debugging-port=${debuggerPort}`,
    `--user-data-dir=${profileDirectory}`,
    '--no-first-run',
    '--no-default-browser-check',
    'about:blank',
  ],
  { stdio: 'ignore', windowsHide: true },
);

class Cdp {
  constructor(url) {
    this.socket = new WebSocket(url);
    this.id = 1;
    this.pending = new Map();
    this.errors = [];
  }
  async connect() {
    await new Promise((resolve, reject) => {
      this.socket.addEventListener('open', resolve, { once: true });
      this.socket.addEventListener('error', reject, { once: true });
    });
    this.socket.addEventListener('message', (event) => this.message(event.data));
    await Promise.all([
      this.send('Page.enable'),
      this.send('Runtime.enable'),
      this.send('Log.enable'),
      this.send('Network.enable'),
    ]);
  }
  message(raw) {
    const item = JSON.parse(raw);
    if (item.id) {
      const pending = this.pending.get(item.id);
      if (!pending) return;
      this.pending.delete(item.id);
      item.error ? pending.reject(new Error(item.error.message)) : pending.resolve(item.result);
      return;
    }
    if (item.method === 'Runtime.exceptionThrown')
      this.errors.push(`exception: ${item.params.exceptionDetails.text}`);
    if (item.method === 'Runtime.consoleAPICalled' && item.params.type === 'error')
      this.errors.push(
        `console: ${item.params.args.map((arg) => arg.value ?? arg.description ?? '').join(' ')}`,
      );
    if (item.method === 'Log.entryAdded' && item.params.entry.level === 'error')
      this.errors.push(`log: ${item.params.entry.text}`);
  }
  send(method, params = {}) {
    const id = this.id++;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.socket.send(JSON.stringify({ id, method, params }));
    });
  }
  async eval(expression) {
    const result = await this.send('Runtime.evaluate', {
      expression,
      awaitPromise: true,
      returnByValue: true,
    });
    if (result.exceptionDetails) throw new Error(result.exceptionDetails.text);
    return result.result.value;
  }
  async navigate(path) {
    await this.send('Page.navigate', { url: `${baseUrl}${path}` });
    await this.wait(() => document.readyState === 'complete');
  }
  async reload() {
    await this.send('Page.reload', { ignoreCache: true });
    await this.wait(() => document.readyState === 'complete');
  }
  async wait(predicate, timeout = 20000) {
    const source = `Boolean((${predicate.toString()})())`;
    const start = Date.now();
    while (Date.now() - start < timeout) {
      if (await this.eval(source)) return;
      await sleep(100);
    }
    throw new Error(`Browser condition timed out: ${predicate}`);
  }
  close() {
    this.socket.close();
  }
}

async function debuggerPages() {
  for (let attempt = 0; attempt < 100; attempt++) {
    try {
      const response = await fetch(`http://127.0.0.1:${debuggerPort}/json/list`);
      if (response.ok) return response.json();
    } catch {}
    await sleep(100);
  }
  throw new Error('Browser DevTools endpoint did not start');
}

async function login(client, email) {
  await client.eval(
    `(() => { const set = (selector, value) => { const input = document.querySelector(selector); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, value); input.dispatchEvent(new Event('input', { bubbles: true })); }; set('input[type="email"]', ${JSON.stringify(email)}); set('input[type="password"]', 'EmulatorOnly!234'); document.querySelector('button[type="submit"]').click(); })()`,
  );
}

let client;
try {
  const pages = await debuggerPages(),
    page = pages.find((item) => item.type === 'page');
  assert.ok(page?.webSocketDebuggerUrl);
  client = new Cdp(page.webSocketDebuggerUrl);
  await client.connect();
  await client.navigate('/login');
  await client.wait(() => !!document.querySelector('form'));
  await login(client, 'admin.step3@example.test');
  await client.wait(
    () =>
      location.pathname === '/app/constats' && document.body.innerText.includes('STEP3-SYNTHETIC'),
  );
  await client.navigate('/app/constats/step3-constat');
  try {
    await client.wait(
      () =>
        document.body.innerText.toLocaleLowerCase('fr').includes('résumé du constat') &&
        document.body.innerText.includes('Avant'),
    );
  } catch (error) {
    throw new Error(
      `${error.message}\nVisible page:\n${await client.eval('document.body.innerText')}`,
    );
  }
  console.log('PASS admin deep link renders authoritative detail');

  await client.eval(
    `Array.from(document.querySelectorAll('button')).find((button) => button.textContent.includes('Afficher')).click()`,
  );
  await client.wait(() => {
    const image = document.querySelector('.evidence-viewer img');
    return image?.src.startsWith('blob:') && image.complete && image.naturalWidth > 0;
  });
  const loadedUrl = await client.eval(`document.querySelector('.evidence-viewer img').src`);
  console.log('PASS callable image evidence renders from a Blob URL');

  await client.reload();
  await client.wait(
    () =>
      location.pathname === '/app/constats/step3-constat' &&
      document.body.innerText.toLocaleLowerCase('fr').includes('résumé du constat'),
  );
  console.log('PASS detail refresh restores the admin session and canonical detail');

  await client.navigate('/app/constats/step3-missing');
  await client.wait(
    () =>
      document.body.innerText.includes('STEP3-MISSING') &&
      document.body.innerText.includes('Preuve indisponible'),
  );
  await client.eval(
    `Array.from(document.querySelectorAll('button')).find((button) => button.textContent.includes('Afficher')).click()`,
  );
  await client.wait(() => document.body.innerText.includes('momentanément indisponible'));
  console.log('PASS missing evidence object produces a safe unavailable state');

  await client.navigate('/app/constats/step3-constat');
  await client.wait(() => document.body.innerText.includes('Avant'));
  await client.send('Network.setBlockedURLs', { urls: ['http://127.0.0.1:5001/*'] });
  await client.eval(
    `Array.from(document.querySelectorAll('button')).find((button) => button.textContent.includes('Afficher')).click()`,
  );
  await client.wait(() => document.body.innerText.includes('momentanément indisponible'));
  assert.equal(await client.eval(`document.body.innerText.includes('STEP3-SYNTHETIC')`), true);
  await client.send('Network.setBlockedURLs', { urls: [] });
  console.log('PASS Functions unavailable keeps the detail usable with a safe error state');

  await client.eval(
    `Array.from(document.querySelectorAll('button')).find((button) => button.textContent.includes('Se déconnecter')).click()`,
  );
  await client.wait(() => location.pathname === '/login');
  assert.equal(
    await client.eval(`fetch(${JSON.stringify(loadedUrl)}).then(() => true).catch(() => false)`),
    false,
  );
  console.log('PASS logout revokes the loaded private evidence URL');

  await client.navigate('/app/constats/step3-constat');
  await client.wait(() => location.pathname === '/login');
  console.log('PASS unauthenticated detail route redirects to login');
  await login(client, 'user.step3@example.test');
  try {
    await client.wait(
      () => location.pathname === '/access-denied' || !!document.querySelector('.error'),
    );
  } catch (error) {
    throw new Error(
      `${error.message}\nVisible page:\n${await client.eval('document.body.innerText')}`,
    );
  }
  assert.equal(await client.eval(`document.body.innerText.includes('STEP3-SYNTHETIC')`), false);
  console.log('PASS normal user receives no protected detail flash');

  const unexpected = [...new Set(client.errors)].filter(
    (error) =>
      !error.includes('favicon.ico') &&
      !error.includes('Failed to fetch') &&
      !error.includes('Evidence service temporarily unavailable') &&
      !error.includes('503 (Service Unavailable)') &&
      !error.includes('net::ERR_FILE_NOT_FOUND'),
  );
  assert.deepEqual(unexpected, []);
  console.log('PASS browser console has no unexpected Angular or Firebase errors');
} finally {
  client?.close();
  chrome.kill();
  await sleep(500);
  rmSync(profileDirectory, { recursive: true, force: true });
}
