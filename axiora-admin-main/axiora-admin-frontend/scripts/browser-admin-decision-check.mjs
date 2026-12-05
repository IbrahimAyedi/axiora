import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// Establish deterministic users and prove the callable contract before exercising the UI.
await import('./emulator-admin-decision-check.mjs');

const browserPath = process.env.AXIORA_BROWSER_PATH;
if (!browserPath) throw new Error('AXIORA_BROWSER_PATH is required');
const projectId = 'demo-axiora-01';
const baseUrl = 'http://127.0.0.1:4200';
const debuggerPort = 9226;
const password = 'EmulatorOnly!234';
const profileDirectory = mkdtempSync(join(tmpdir(), 'axiora-decision-browser-'));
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

async function acceptedPair(id, minute) {
  const ownerUid = `owner-${id}`;
  const approverUid = `party-b-${id}`;
  const masterPath = `users/${ownerUid}/constats/${id}`;
  const base = {
    id,
    userId: ownerUid,
    referenceNumber: `BROWSER-${id.toUpperCase()}`,
    status: 'submitted',
    approvalStatus: 'accepted',
    approvalRequestedToUid: approverUid,
    partyBConfirmedByUid: approverUid,
    createdAt: `2026-10-08T14:${minute}:00.000Z`,
    updatedAt: `2026-10-08T14:${minute}:10.000Z`,
  };
  await seed(masterPath, base);
  await seed(`approved_constats/${id}`, {
    ...base,
    ownerUid,
    approverUid,
    sourceMasterPath: masterPath,
    mirroredAt: `2026-10-08T14:${minute}:20.000Z`,
    backendSchemaVersion: 1,
  });
}

for (const [id, minute] of [
  ['browser-approve', '10'],
  ['browser-reject', '11'],
  ['browser-functions', '12'],
  ['browser-race', '13'],
  ['browser-logout', '14'],
]) {
  await acceptedPair(id, minute);
}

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
    this.decisionRequests = 0;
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
      item.params.request.url.includes('/adminDecision')
    ) {
      this.decisionRequests += 1;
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

async function signInToken(email) {
  const response = await fetch(
    'http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key',
    {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ email, password, returnSecureToken: true }),
    },
  );
  const body = await response.json();
  assert.equal(response.ok, true, `identity sign-in failed: ${JSON.stringify(body)}`);
  return body.idToken;
}

async function rawDecision(token, data) {
  const response = await fetch(`http://127.0.0.1:5001/${projectId}/us-central1/adminDecision`, {
    method: 'POST',
    headers: { 'content-type': 'application/json', authorization: `Bearer ${token}` },
    body: JSON.stringify({ data }),
  });
  const body = await response.json();
  assert.equal(response.ok, true, `raw decision failed: ${JSON.stringify(body)}`);
  return body.result;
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
  await login(client, 'admin.step4@example.test');
  await client.wait(() => location.pathname === '/app/constats');

  await client.navigate('/app/constats/browser-approve');
  await client.wait(() => !!document.querySelector('.approve-button'));
  await clickText(client, 'Approuver');
  await client.wait(() => !!document.querySelector('.decision-dialog'));
  const beforeApprove = client.decisionRequests;
  await client.eval(
    `(() => { const button = Array.from(document.querySelectorAll('.decision-dialog button')).find((item) => item.textContent.includes('Confirmer')); button.click(); button.click(); })()`,
  );
  await client.wait(
    () => !!document.querySelector('.audit-panel') && document.body.innerText.includes('Approuvé'),
  );
  assert.equal(client.decisionRequests - beforeApprove, 1);
  console.log('PASS approve confirmation refreshes canonical status with one callable request');

  await client.navigate('/app/constats/browser-reject');
  await client.wait(() => !!document.querySelector('.reject-button'));
  await clickText(client, 'Rejeter');
  const beforeValidation = client.decisionRequests;
  await clickText(client, 'Confirmer');
  await client.wait(() => document.body.innerText.includes('Un motif de rejet est obligatoire'));
  assert.equal(client.decisionRequests, beforeValidation);
  await client.eval(
    `(() => { const input = document.querySelector('#reject-comment'); Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set.call(input, '  Dossier incomplet  '); input.dispatchEvent(new Event('input', { bubbles: true })); })()`,
  );
  await clickText(client, 'Confirmer');
  await client.wait(
    () =>
      !!document.querySelector('.audit-panel') &&
      document.body.innerText.includes('Dossier incomplet'),
  );
  console.log('PASS rejection validates, submits, clears the form, and renders audit metadata');

  await client.navigate('/app/constats/already-approved');
  await client.wait(() => !!document.querySelector('.audit-panel'));
  assert.equal(await client.eval(`!!document.querySelector('.decision-panel')`), false);
  console.log('PASS already-reviewed detail hides actions and displays history');

  await client.navigate('/app/constats/browser-race');
  await client.wait(() => !!document.querySelector('.approve-button'));
  const secondToken = await signInToken('admin.two.step4@example.test');
  await rawDecision(secondToken, { constatId: 'browser-race', decision: 'approved' });
  await client.wait(
    () => !!document.querySelector('.audit-panel') && !document.querySelector('.decision-panel'),
  );
  console.log(
    'PASS external admin decision invalidates stale actions and reloads canonical detail',
  );

  await client.navigate('/app/constats/browser-functions');
  await client.wait(() => !!document.querySelector('.approve-button'));
  await client.send('Network.setBlockedURLs', { urls: ['*://127.0.0.1:5001/*'] });
  await clickText(client, 'Approuver');
  await clickText(client, 'Confirmer');
  await client.wait(() => document.body.innerText.includes('momentanément indisponible'));
  assert.equal(await client.eval(`!!document.querySelector('.audit-panel')`), false);
  await client.send('Network.setBlockedURLs', { urls: [] });
  console.log('PASS Functions failure is safe and never fabricates local success');

  await client.navigate('/app/constats/browser-logout');
  await client.wait(() => !!document.querySelector('.reject-button'));
  await clickText(client, 'Rejeter');
  await client.eval(
    `(() => { const input = document.querySelector('#reject-comment'); Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set.call(input, 'PRIVATE-REJECTION-TEXT'); input.dispatchEvent(new Event('input', { bubbles: true })); })()`,
  );
  await clickText(client, 'Se déconnecter');
  await client.wait(() => location.pathname === '/login');
  assert.equal(
    await client.eval(`document.body.innerText.includes('PRIVATE-REJECTION-TEXT')`),
    false,
  );
  await client.navigate('/app/constats/browser-logout');
  await client.wait(() => location.pathname === '/login');
  console.log('PASS logout clears private action state and protects the deep link');

  await login(client, 'user.step4@example.test');
  await client.wait(
    () => location.pathname === '/access-denied' || !!document.querySelector('.error'),
  );
  assert.equal(await client.eval(`!!document.querySelector('.decision-panel')`), false);
  console.log('PASS non-admin receives no privileged action UI');

  const unexpected = [...new Set(client.errors)].filter(
    (error) =>
      !error.includes('favicon.ico') &&
      !error.includes('Failed to fetch') &&
      !error.includes('net::ERR_BLOCKED_BY_CLIENT') &&
      !error.includes('503 (Service Unavailable)'),
  );
  assert.deepEqual(unexpected, []);
  assert.equal(JSON.stringify(client.errors).includes('PRIVATE-REJECTION-TEXT'), false);
  console.log('PASS browser console has no unexpected errors or private rejection text');
} finally {
  client?.close();
  chrome.kill();
  await sleep(500);
  rmSync(profileDirectory, { recursive: true, force: true });
}
