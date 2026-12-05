import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

await import('./emulator-insurance-change-check.mjs');

const browserPath = process.env.AXIORA_BROWSER_PATH;
if (!browserPath) throw new Error('AXIORA_BROWSER_PATH is required');
const projectId = 'demo-axiora-01';
const baseUrl = 'http://127.0.0.1:4200';
const debuggerPort = 9227;
const password = 'EmulatorOnly!234';
const profileDirectory = mkdtempSync(join(tmpdir(), 'axiora-insurance-browser-'));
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

let sequence = 20;
async function pendingRequest(id) {
  sequence += 1;
  const userId = `browser-user-${id}`;
  const oldNumber = `BROWSER-OLD-${sequence}`;
  const newNumber = `BROWSER-NEW-${sequence}`;
  await seed(`users/${userId}`, {
    uid: userId,
    fullName: `Browser User ${sequence}`,
    email: `${userId}@example.test`,
    phone: '555-0200',
    insuranceNumber: oldNumber,
  });
  await seed(`users/${userId}/profile/insurance`, {
    id: `insurance_${userId}`,
    userId,
    insuranceNumber: oldNumber,
    contractNumber: oldNumber,
    companyName: 'Axiora Assurance',
    createdAt: '2026-10-08T09:00:00.000Z',
    updatedAt: '2026-10-08T09:00:00.000Z',
  });
  await seed(`insurance_users/${oldNumber}`, {
    uid: userId,
    status: 'active',
    createdAt: '2026-10-08T09:00:00.000Z',
  });
  await seed(`insurance_change_requests/${id}`, {
    id,
    userId,
    userEmail: `${userId}@example.test`,
    userFullName: `Browser User ${sequence}`,
    oldInsuranceNumber: oldNumber,
    requestedInsuranceNumber: newNumber,
    status: 'pending',
    reason: 'Contrat renouvelé',
    createdAt: `2026-10-08T15:${sequence}:00.000Z`,
    reviewedAt: null,
    reviewedBy: null,
    adminComment: null,
  });
  return { id, userId, oldNumber, newNumber };
}

const approveFixture = await pendingRequest('browser-insurance-approve');
await pendingRequest('browser-insurance-reject');
await pendingRequest('browser-insurance-functions');
await pendingRequest('browser-insurance-logout');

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
    this.reviewRequests = 0;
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
    if (
      item.method === 'Network.requestWillBeSent' &&
      item.params.request.method === 'POST' &&
      (item.params.request.url.includes('/approveInsuranceChange') ||
        item.params.request.url.includes('/rejectInsuranceChange'))
    ) {
      this.reviewRequests += 1;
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
  async wait(predicate, timeout = 20000) {
    const source = `Boolean((${predicate.toString()})())`;
    const start = Date.now();
    while (Date.now() - start < timeout) {
      if (await this.eval(source)) return;
      await sleep(100);
    }
    throw new Error(
      `Browser condition timed out: ${predicate}\n${await this.eval('document.body.innerText')}`,
    );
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
    `(() => { const set = (selector, value) => { const input = document.querySelector(selector); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, value); input.dispatchEvent(new Event('input', { bubbles: true })); }; set('input[type="email"]', ${JSON.stringify(email)}); set('input[type="password"]', ${JSON.stringify(password)}); document.querySelector('button[type="submit"]').click(); })()`,
  );
}

async function clickText(client, text) {
  await client.eval(
    `Array.from(document.querySelectorAll('button')).find((button) => button.textContent.trim().includes(${JSON.stringify(text)}))?.click()`,
  );
}

async function firestoreDocument(path) {
  const response = await fetch(
    `http://127.0.0.1:8085/v1/projects/${projectId}/databases/(default)/documents/${path}`,
    { headers: { authorization: 'Bearer owner' } },
  );
  if (!response.ok) throw new Error(`document read failed: ${await response.text()}`);
  return response.json();
}

let client;
try {
  const pages = await debuggerPages();
  const page = pages.find((item) => item.type === 'page');
  assert.ok(page?.webSocketDebuggerUrl);
  client = new Cdp(page.webSocketDebuggerUrl);
  await client.connect();
  await client.navigate('/login');
  await client.wait(() => !!document.querySelector('form'));
  await login(client, 'admin.step5@example.test');
  await client.wait(() => location.pathname === '/app/constats');
  await client.navigate('/app/insurance');
  await client.wait(
    () =>
      document.body.innerText.includes('BROWSER-OLD-21') &&
      document.body.innerText.includes('BROWSER-OLD-22'),
  );
  console.log('PASS admin insurance queue renders canonical pending requests');

  await client.navigate('/app/insurance/browser-insurance-approve');
  await client.wait(() => !!document.querySelector('.approve-button'));
  await clickText(client, 'Approuver');
  await client.wait(() => !!document.querySelector('.review-dialog'));
  const beforeApprove = client.reviewRequests;
  await client.eval(
    `(() => { const button = Array.from(document.querySelectorAll('.review-dialog button')).find((item) => item.textContent.includes('Confirmer')); button.click(); button.click(); })()`,
  );
  await client.wait(() => !!document.querySelector('.audit-panel'));
  assert.equal(client.reviewRequests - beforeApprove, 1);
  const approvedRoot = await firestoreDocument(`users/${approveFixture.userId}`);
  assert.equal(approvedRoot.fields.insuranceNumber.stringValue, approveFixture.newNumber);
  console.log('PASS approval confirms once and refreshes canonical request/profile state');

  await client.navigate('/app/insurance/browser-insurance-reject');
  await client.wait(() => !!document.querySelector('.reject-button'));
  await clickText(client, 'Rejeter');
  const beforeValidation = client.reviewRequests;
  await clickText(client, 'Confirmer');
  await client.wait(() => document.body.innerText.includes('Un motif de rejet est obligatoire'));
  assert.equal(client.reviewRequests, beforeValidation);
  await client.eval(
    `(() => { const input = document.querySelector('#insurance-reject-comment'); Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set.call(input, '  Justificatif invalide  '); input.dispatchEvent(new Event('input', { bubbles: true })); })()`,
  );
  await clickText(client, 'Confirmer');
  await client.wait(
    () =>
      !!document.querySelector('.audit-panel') &&
      document.body.innerText.includes('Justificatif invalide'),
  );
  console.log('PASS rejection validation and canonical audit refresh');

  await client.navigate('/app/insurance/insurance-approve');
  await client.wait(() => !!document.querySelector('.audit-panel'));
  assert.equal(await client.eval(`!!document.querySelector('.review-panel')`), false);
  console.log('PASS already-reviewed request hides actions and displays history');

  await client.navigate('/app/insurance/browser-insurance-functions');
  await client.wait(() => !!document.querySelector('.approve-button'));
  await client.send('Network.setBlockedURLs', { urls: ['*://127.0.0.1:5001/*'] });
  await clickText(client, 'Approuver');
  await clickText(client, 'Confirmer');
  await client.wait(() => document.body.innerText.includes('momentanément indisponible'));
  assert.equal(await client.eval(`!!document.querySelector('.audit-panel')`), false);
  await client.send('Network.setBlockedURLs', { urls: [] });
  console.log('PASS Functions failure is safe and never fabricates approval');

  await client.navigate('/app/insurance/browser-insurance-logout');
  await client.wait(() => !!document.querySelector('.reject-button'));
  await clickText(client, 'Rejeter');
  await client.eval(
    `(() => { const input = document.querySelector('#insurance-reject-comment'); Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set.call(input, 'PRIVATE-INSURANCE-COMMENT'); input.dispatchEvent(new Event('input', { bubbles: true })); })()`,
  );
  await clickText(client, 'Se déconnecter');
  await client.wait(() => location.pathname === '/login');
  assert.equal(
    await client.eval(`document.body.innerText.includes('PRIVATE-INSURANCE-COMMENT')`),
    false,
  );
  await client.navigate('/app/insurance/browser-insurance-logout');
  await client.wait(() => location.pathname === '/login');
  console.log('PASS logout clears private review state and protects the route');

  await login(client, 'user.step5@example.test');
  await client.wait(
    () => location.pathname === '/access-denied' || !!document.querySelector('.error'),
  );
  assert.equal(await client.eval(`!!document.querySelector('.review-panel')`), false);
  console.log('PASS normal user receives no insurance review UI');

  const unexpected = [...new Set(client.errors)].filter(
    (error) =>
      !error.includes('favicon.ico') &&
      !error.includes('Failed to fetch') &&
      !error.includes('net::ERR_BLOCKED_BY_CLIENT') &&
      !error.includes('503 (Service Unavailable)'),
  );
  assert.deepEqual(unexpected, []);
  assert.equal(JSON.stringify(client.errors).includes('PRIVATE-INSURANCE-COMMENT'), false);
  console.log('PASS browser console has no unexpected errors, duplicate calls, or private text');
} finally {
  client?.close();
  chrome.kill();
  await sleep(500);
  rmSync(profileDirectory, { recursive: true, force: true });
}
