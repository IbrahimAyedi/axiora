import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const { notificationAdminUid } = await import('./emulator-admin-notification-check.mjs');
const browserPath = process.env.AXIORA_BROWSER_PATH;
if (!browserPath) throw new Error('AXIORA_BROWSER_PATH is required');
const projectId = 'demo-axiora-01';
const baseUrl = 'http://127.0.0.1:4200';
const debuggerPort = 9229;
const password = 'EmulatorOnly!234';
const profileDirectory = mkdtempSync(join(tmpdir(), 'axiora-notifications-browser-'));
const sleep = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));
function encode(value) {
  if (value === null) return { nullValue: null };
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
async function createIdentity(email) {
  const response = await fetch(
    'http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=fake',
    {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ email, password, returnSecureToken: true }),
    },
  );
  const body = await response.text();
  assert.equal(response.ok, true, `identity seed failed: ${body}`);
  return JSON.parse(body).localId;
}
async function document(path) {
  const response = await fetch(
    `http://127.0.0.1:8085/v1/projects/${projectId}/databases/(default)/documents/${path}`,
    { headers: { authorization: 'Bearer owner' } },
  );
  const body = await response.text();
  assert.equal(response.ok, true, `document read failed: ${body}`);
  return JSON.parse(body);
}
await seed('approved_constats/constat-browser', {
  id: 'constat-browser',
  userId: 'owner-browser',
  ownerUid: 'owner-browser',
  approverUid: 'party-browser',
  referenceNumber: 'AX-NOTIFICATION-001',
  status: 'submitted',
  approvalStatus: 'accepted',
  adminReviewStatus: 'approved',
  sourceMasterPath: 'users/owner-browser/constats/constat-browser',
  mirroredAt: '2026-10-08T15:00:00.000Z',
});
await seed('insurance_change_requests/request-browser', {
  id: 'request-browser',
  userId: 'insurance-owner',
  userEmail: 'insurance@example.test',
  userFullName: 'Insurance Browser User',
  oldInsuranceNumber: 'OLD-NOTIF',
  requestedInsuranceNumber: 'NEW-NOTIF',
  status: 'rejected',
  reason: 'Browser fixture',
  createdAt: '2026-10-08T14:00:00.000Z',
  reviewedAt: '2026-10-08T14:30:00.000Z',
  reviewedBy: 'admin',
  adminComment: 'Fixture rejected',
});
const secondAdminUid = await createIdentity('admin2.step6b@example.test');
await seed(`users/${secondAdminUid}`, {
  uid: secondAdminUid,
  role: 'admin',
  fullName: 'Second Notification Admin',
  email: 'admin2.step6b@example.test',
});
await seed(`users/${secondAdminUid}/notifications/second-admin-only`, {
  id: 'second-admin-only',
  userId: secondAdminUid,
  type: 'constat_request',
  title: 'SECOND-ADMIN-ONLY',
  body: 'Only the second admin may see this.',
  read: false,
  createdAt: '2026-10-08T18:00:00.000Z',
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
async function pages() {
  for (let attempt = 0; attempt < 100; attempt += 1) {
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
async function logout(client) {
  await client.eval(
    `Array.from(document.querySelectorAll('button')).find((button) => button.textContent.includes('Se déconnecter'))?.click()`,
  );
  await client.wait(() => location.pathname === '/login');
}
async function clickNotificationAction(client, id, label) {
  await client.eval(
    `(() => { const card = document.querySelector('[data-notification-id="${id}"]'); Array.from(card.querySelectorAll('button')).find((button) => button.textContent.includes(${JSON.stringify(label)}))?.click(); })()`,
  );
}

let client;
try {
  const page = (await pages()).find((item) => item.type === 'page');
  assert.ok(page?.webSocketDebuggerUrl);
  client = new Cdp(page.webSocketDebuggerUrl);
  await client.connect();
  await client.navigate('/app/notifications');
  await client.wait(() => location.pathname === '/login');
  console.log('PASS unauthenticated notifications route redirects to login');
  await login(client, 'admin.step6b@example.test');
  await client.wait(() => location.pathname === '/app/constats');
  await client.navigate('/app/notifications');
  await client.wait(
    () =>
      !!document.querySelector('[data-testid="notification-list"]') &&
      document.body.innerText.includes('Title notification-unknown'),
  );
  assert.equal(await client.eval(`document.body.innerText.includes('OTHER-USER-PRIVATE')`), false);
  assert.equal(await client.eval(`document.body.innerText.includes('javascript:alert(1)')`), false);
  console.log(
    'PASS current admin notification center renders without cross-recipient or arbitrary URL data',
  );
  const unread = await client.eval(
    `Number(document.querySelector('[data-testid="unread-count"]').textContent.trim())`,
  );
  const shellUnread = await client.eval(
    `Number(document.querySelector('[data-testid="shell-unread-count"]').textContent.trim())`,
  );
  assert.equal(unread, shellUnread);
  assert.ok(unread > 0);
  console.log('PASS loaded-window unread count matches the shell badge');
  await clickNotificationAction(
    client,
    'notif_admin_approved_constat-browser',
    'Ouvrir la ressource',
  );
  await client.wait(
    () =>
      location.pathname === '/app/constats/constat-browser' &&
      document.body.innerText.includes('AX-NOTIFICATION-001'),
  );
  console.log('PASS verified constat notification uses safe internal navigation');
  await client.navigate('/app/notifications');
  await client.wait(
    () =>
      !!document.querySelector('[data-notification-id="notif_insurance_rejected_request-browser"]'),
  );
  await clickNotificationAction(
    client,
    'notif_insurance_rejected_request-browser',
    'Ouvrir la ressource',
  );
  await client.wait(
    () =>
      location.pathname === '/app/insurance/request-browser' &&
      document.body.innerText.includes('OLD-NOTIF'),
  );
  const updated = await document(
    `users/${notificationAdminUid}/notifications/notif_insurance_rejected_request-browser`,
  );
  assert.equal(updated.fields.read.booleanValue, true);
  console.log('PASS insurance link navigates internally and canonical read state updates');
  await client.navigate('/app/notifications');
  await client.wait(
    () =>
      document.body.innerText.includes('Type inconnu') &&
      !!document.querySelector('[data-testid="malformed-notification"]'),
  );
  assert.equal(
    await client.eval(`location.protocol === 'http:' && location.host === '127.0.0.1:4200'`),
    true,
  );
  console.log('PASS unknown and malformed notifications render safely without URL execution');
  await logout(client);
  await client.navigate('/app/notifications');
  await client.wait(() => location.pathname === '/login');
  assert.equal(
    await client.eval(`document.body.innerText.includes('Title notification-unknown')`),
    false,
  );
  console.log('PASS logout clears notifications and protects the route');
  await login(client, 'user.step6b@example.test');
  await client.wait(
    () => location.pathname === '/access-denied' || !!document.querySelector('.error'),
  );
  assert.equal(
    await client.eval(`!!document.querySelector('[data-testid="notification-list"]')`),
    false,
  );
  console.log('PASS non-admin direct route is denied without protected content');
  await client.navigate('/login');
  await client.wait(() => !!document.querySelector('form'));
  await login(client, 'admin2.step6b@example.test');
  await client.wait(() => location.pathname === '/app/constats');
  await client.navigate('/app/notifications');
  await client.wait(() => document.body.innerText.includes('SECOND-ADMIN-ONLY'));
  assert.equal(
    await client.eval(`document.body.innerText.includes('Title notification-unknown')`),
    false,
  );
  console.log('PASS account switch exposes only the second admin recipient path');
  const unexpected = [...new Set(client.errors)].filter((error) => !error.includes('favicon.ico'));
  assert.deepEqual(unexpected, []);
  assert.equal(JSON.stringify(client.errors).includes('OTHER-USER-PRIVATE'), false);
  console.log('PASS browser console has no unexpected errors, URL execution, or private leakage');
} finally {
  client?.close();
  chrome.kill();
  await sleep(500);
  rmSync(profileDirectory, { recursive: true, force: true });
}
