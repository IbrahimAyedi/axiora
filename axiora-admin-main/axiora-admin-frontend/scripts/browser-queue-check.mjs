import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const browserPath = process.env.AXIORA_BROWSER_PATH;
if (!browserPath) throw new Error('AXIORA_BROWSER_PATH is required');
const projectId = 'demo-axiora-01';
const baseUrl = 'http://127.0.0.1:4200';
const debuggerPort = 9224;
const profileDirectory = mkdtempSync(join(tmpdir(), 'axiora-queue-browser-'));
const processHandle = spawn(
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
  return { stringValue: value };
}

async function seed(path, fields) {
  const response = await fetch(
    `http://127.0.0.1:8085/v1/projects/${projectId}/databases/(default)/documents/${path}`,
    {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json', Authorization: 'Bearer owner' },
      body: JSON.stringify({
        fields: Object.fromEntries(
          Object.entries(fields).map(([key, value]) => [key, encode(value)]),
        ),
      }),
    },
  );
  assert.equal(response.ok, true, `browser fixture seed failed: ${await response.text()}`);
}

async function deleteQueue() {
  const response = await fetch(
    `http://127.0.0.1:8085/v1/projects/${projectId}/databases/(default)/documents/approved_constats`,
    {
      headers: { Authorization: 'Bearer owner' },
    },
  );
  if (!response.ok) return;
  const body = await response.json();
  for (const document of body.documents ?? []) {
    await fetch(`http://127.0.0.1:8085/v1/${document.name}`, {
      method: 'DELETE',
      headers: { Authorization: 'Bearer owner' },
    });
  }
}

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
    if (
      item.method === 'Network.loadingFailed' &&
      !item.params.canceled &&
      item.params.errorText !== 'net::ERR_ABORTED'
    )
      this.errors.push(`network: ${item.params.errorText}`);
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
  async wait(predicate, timeout = 15000) {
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

async function login(client, email) {
  await client.eval(
    `(() => { const set = (selector, value) => { const input = document.querySelector(selector); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, value); input.dispatchEvent(new Event('input', { bubbles: true })); }; set('input[type="email"]', ${JSON.stringify(email)}); set('input[type="password"]', 'EmulatorOnly!234'); document.querySelector('button[type="submit"]').click(); })()`,
  );
}

async function waitDebugger() {
  for (let attempt = 0; attempt < 80; attempt++) {
    try {
      const response = await fetch(`http://127.0.0.1:${debuggerPort}/json/list`);
      if (response.ok) return response.json();
    } catch {}
    await sleep(100);
  }
  throw new Error('Browser DevTools endpoint did not start');
}

let client;
try {
  await deleteQueue();
  const pages = await waitDebugger();
  const page = pages.find((item) => item.type === 'page');
  assert.ok(page?.webSocketDebuggerUrl);
  client = new Cdp(page.webSocketDebuggerUrl);
  await client.connect();
  await client.navigate('/login');
  await client.wait(() => !!document.querySelector('form'));
  await login(client, 'admin.step2@example.test');
  await client.wait(
    () =>
      location.pathname === '/app/constats' &&
      document.body.innerText.includes('Aucun constat à examiner'),
  );
  console.log('PASS admin login renders empty queue state');

  const browserValid = {
    id: 'browser-valid',
    userId: 'owner-a',
    ownerUid: 'owner-a',
    approverUid: 'party-b',
    referenceNumber: 'AX-BROWSER-001',
    status: 'submitted',
    approvalStatus: 'accepted',
    adminReviewStatus: null,
    createdAt: '2026-10-07T09:00:00.000Z',
    submittedAt: '2026-10-07T09:30:00.000Z',
    accidentLocation: 'Tunis',
    accidentDescription: 'Collision légère',
    driverSnapshot: { fullName: 'Amina Ben Ali' },
    partyBDriverSnapshot: { fullName: 'Karim Trabelsi' },
    vehicleSnapshot: { brand: 'Peugeot', model: '208', plateNumber: '123 TUN 4567' },
    photoScanIds: ['scan-1'],
    supportingDocumentScanIds: [],
    sourceMasterPath: 'users/owner-a/constats/browser-valid',
    mirroredAt: '2026-10-07T09:40:00.000Z',
  };
  await seed('users/owner-a/constats/browser-valid', browserValid);
  await seed('approved_constats/browser-valid', browserValid);
  await seed('approved_constats/browser-approved', {
    id: 'browser-approved',
    userId: 'owner-c',
    ownerUid: 'owner-c',
    approverUid: 'party-d',
    referenceNumber: 'AX-BROWSER-002',
    status: 'submitted',
    approvalStatus: 'accepted',
    adminReviewStatus: 'approved',
    createdAt: 'bad-optional-date',
    mirroredAt: '2026-10-06T10:40:00.000Z',
  });
  await client.wait(
    () =>
      document.body.innerText.includes('AX-BROWSER-001') &&
      document.body.innerText.includes('AX-BROWSER-002'),
  );
  console.log('PASS realtime queue renders multiple canonical fixtures');

  await client.eval(
    `Array.from(document.querySelectorAll('.constat-card')).find((button) => button.textContent.includes('AX-BROWSER-001')).click()`,
  );
  await client.wait(
    () =>
      location.pathname === '/app/constats/browser-valid' &&
      document.body.innerText.includes('Collision légère') &&
      document.body.innerText.includes('Amina Ben Ali'),
  );
  console.log('PASS read-only detail renders canonical mirror data');
  await client.reload();
  await client.wait(
    () =>
      location.pathname === '/app/constats/browser-valid' &&
      document.body.innerText.includes('AX-BROWSER-001'),
  );
  console.log('PASS hard refresh restores admin session and queue detail');

  await client.eval(
    `(() => { const input = document.querySelector('input[formcontrolname="search"]'); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, '002'); input.dispatchEvent(new Event('input', { bubbles: true })); })()`,
  );
  await client.wait(
    () =>
      !document.querySelector('.constat-list')?.innerText.includes('AX-BROWSER-001') &&
      document.body.innerText.includes('AX-BROWSER-002'),
  );
  console.log('PASS reference text filter');

  await client.eval(
    `Array.from(document.querySelectorAll('button')).find((button) => button.textContent.includes('Se déconnecter')).click()`,
  );
  await client.wait(() => location.pathname === '/login');
  await client.navigate('/app/constats');
  await client.wait(() => location.pathname === '/login');
  console.log('PASS unauthenticated queue deep link redirects to login');
  await login(client, 'user.step2@example.test');
  await client.wait(
    () => location.pathname === '/access-denied' || !!document.querySelector('.error'),
  );
  assert.equal(await client.eval(`document.body.innerText.includes('AX-BROWSER-001')`), false);
  console.log('PASS normal user cannot access queue');

  if (await client.eval(`location.pathname === '/access-denied'`)) {
    await client.eval(
      `Array.from(document.querySelectorAll('button')).find((button) => button.textContent.includes('Retour')).click()`,
    );
    await client.wait(() => location.pathname === '/login');
  }
  await login(client, 'admin.step2@example.test');
  await client.wait(() => location.pathname === '/app/constats');
  const identityResponse = await fetch(
    'http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key',
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        email: 'admin.step2@example.test',
        password: 'EmulatorOnly!234',
        returnSecureToken: true,
      }),
    },
  );
  const identity = await identityResponse.json();
  assert.equal(
    identityResponse.ok,
    true,
    `admin identity lookup failed: ${JSON.stringify(identity)}`,
  );
  const adminUid = identity.localId;
  await seed(`users/${adminUid}`, {
    uid: adminUid,
    role: 'user',
    firstName: 'Admin',
    lastName: 'Queue',
  });
  await client.eval(
    `Array.from(document.querySelectorAll('button')).find((button) => button.textContent.includes('Actualiser')).click()`,
  );
  await client.wait(() => document.body.innerText.includes('Accès refusé'), 20000);
  console.log('PASS permission loss renders safe queue error state');

  const relevant = [...new Set(client.errors)].filter(
    (error) =>
      !error.includes('favicon.ico') &&
      !error.includes('Missing or insufficient permissions') &&
      !error.includes('net::ERR_CONNECTION_REFUSED') &&
      !error.includes('WebSocket connection'),
  );
  assert.deepEqual(relevant, []);
  console.log('PASS browser console has no unexpected errors');
} finally {
  client?.close();
  processHandle.kill();
  await sleep(500);
  rmSync(profileDirectory, { recursive: true, force: true });
}
