import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const { dashboardAdminUid, seedDashboardDocument } =
  await import('./emulator-admin-dashboard-check.mjs');
const browserPath = process.env.AXIORA_BROWSER_PATH;
if (!browserPath) throw new Error('AXIORA_BROWSER_PATH is required');
const projectId = 'demo-axiora-01';
const baseUrl = 'http://127.0.0.1:4200';
const debuggerPort = 9230;
const password = 'EmulatorOnly!234';
const profileDirectory = mkdtempSync(join(tmpdir(), 'axiora-dashboard-browser-'));
const sleep = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));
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
async function deleteCollection(path) {
  const response = await fetch(
    `http://127.0.0.1:8085/v1/projects/${projectId}/databases/(default)/documents/${path}`,
    { headers: { authorization: 'Bearer owner' } },
  );
  if (!response.ok) return;
  const body = await response.json();
  for (const item of body.documents ?? []) {
    const deletion = await fetch(`http://127.0.0.1:8085/v1/${item.name}`, {
      method: 'DELETE',
      headers: { authorization: 'Bearer owner' },
    });
    assert.equal(deletion.ok, true);
  }
}
const secondAdminUid = await createIdentity('admin2.step6c@example.test');
await seedDashboardDocument(`users/${secondAdminUid}`, {
  uid: secondAdminUid,
  role: 'admin',
  email: 'admin2.step6c@example.test',
  fullName: 'Second Dashboard Admin',
  createdAt: '2026-10-08T09:00:00.000Z',
});
await seedDashboardDocument(`users/${secondAdminUid}/notifications/second-dashboard-notification`, {
  id: 'second-dashboard-notification',
  userId: secondAdminUid,
  type: 'insurance_change_approved',
  title: 'SECOND-ADMIN-PRIVATE-TITLE',
  body: 'SECOND-ADMIN-PRIVATE-BODY',
  read: false,
  createdAt: '2026-10-08T16:00:00.000Z',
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
async function click(client, selector) {
  const start = Date.now();
  while (Date.now() - start < 20000) {
    if (await client.eval(`!!document.querySelector(${JSON.stringify(selector)})`)) break;
    await sleep(100);
  }
  assert.equal(
    await client.eval(`!!document.querySelector(${JSON.stringify(selector)})`),
    true,
    `Click target did not render: ${selector}`,
  );
  await client.eval(`document.querySelector(${JSON.stringify(selector)})?.click()`);
}
async function logout(client) {
  await client.eval(
    `Array.from(document.querySelectorAll('button')).find((button) => button.textContent.includes('Se déconnecter'))?.click()`,
  );
  await client.wait(() => location.pathname === '/login');
}

let client;
try {
  const page = (await pages()).find((item) => item.type === 'page');
  assert.ok(page?.webSocketDebuggerUrl);
  client = new Cdp(page.webSocketDebuggerUrl);
  await client.connect();
  await client.navigate('/app/dashboard');
  await client.wait(() => location.pathname === '/login');
  console.log('PASS unauthenticated dashboard deep link redirects to login');
  await login(client, 'admin.step6c@example.test');
  await client.wait(() => location.pathname === '/app/constats');
  await client.navigate('/app/dashboard');
  await client.wait(
    () =>
      document.querySelector('[data-testid="pending-constats-card"] strong')?.textContent.trim() ===
        '1' &&
      document
        .querySelector('[data-testid="pending-insurance-card"] strong')
        ?.textContent.trim() === '1' &&
      document.querySelector('[data-testid="users-card"] strong')?.textContent.trim() === '3' &&
      document
        .querySelector('[data-testid="unread-notifications-card"] strong')
        ?.textContent.trim() === '2',
  );
  assert.equal(await client.eval(`document.body.innerText.includes('Fenêtre chargée')`), false);
  for (const privateValue of [
    'private@example.test',
    'PRIVATE-OLD',
    'Private body',
    'Private title',
  ])
    assert.equal(
      await client.eval(`document.body.innerText.includes(${JSON.stringify(privateValue)})`),
      false,
    );
  console.log('PASS dashboard cards reflect exact emulator fixtures without summary PII');
  await click(client, '[data-testid="pending-constats-card"]');
  await client.wait(() => location.pathname === '/app/constats');
  await client.navigate('/app/dashboard');
  await click(client, '[data-testid="pending-insurance-card"]');
  await client.wait(() => location.pathname === '/app/insurance');
  await client.navigate('/app/dashboard');
  await click(client, '[data-testid="users-card"]');
  await client.wait(() => location.pathname === '/app/users');
  await client.navigate('/app/dashboard');
  await click(client, '[data-testid="unread-notifications-card"]');
  await client.wait(() => location.pathname === '/app/notifications');
  console.log('PASS all overview cards navigate to existing secure sections');
  await client.navigate('/app/dashboard');
  await client.wait(
    () =>
      document.querySelector('[data-testid="pending-constats-card"] strong')?.textContent.trim() ===
      '1',
  );
  console.log('PASS dashboard refresh restores the authorized session and data');
  await deleteCollection('approved_constats');
  await deleteCollection('insurance_change_requests');
  await deleteCollection(`users/${dashboardAdminUid}/notifications`);
  await client.wait(
    () =>
      !!document.querySelector('[data-testid="dashboard-empty"]') &&
      document.querySelector('[data-testid="pending-constats-card"] strong')?.textContent.trim() ===
        '0' &&
      document
        .querySelector('[data-testid="pending-insurance-card"] strong')
        ?.textContent.trim() === '0' &&
      document
        .querySelector('[data-testid="unread-notifications-card"] strong')
        ?.textContent.trim() === '0',
  );
  console.log('PASS empty operational fixture state renders cleanly');
  await seedDashboardDocument(`users/${dashboardAdminUid}`, {
    uid: dashboardAdminUid,
    role: 'user',
    email: 'admin.step6c@example.test',
    fullName: 'Dashboard Admin',
  });
  await client.wait(() => !!document.querySelector('[data-testid="dashboard-partial-error"]'));
  assert.equal(
    await client.eval(
      `document.querySelector('[data-testid="unread-notifications-card"] strong')?.textContent.trim()`,
    ),
    '0',
  );
  console.log(
    'PASS authorization loss yields a partial dashboard while own notifications remain usable',
  );
  await seedDashboardDocument(`users/${dashboardAdminUid}`, {
    uid: dashboardAdminUid,
    role: 'admin',
    email: 'admin.step6c@example.test',
    fullName: 'Dashboard Admin',
  });
  await client.eval(
    `Array.from(document.querySelectorAll('button')).find((button) => button.textContent.includes('Actualiser les sources'))?.click()`,
  );
  await client.wait(
    () =>
      !document.querySelector('[data-testid="dashboard-partial-error"]') &&
      document.querySelector('[data-testid="users-card"] strong')?.textContent.trim() === '3',
  );
  await seedDashboardDocument(`users/${dashboardAdminUid}/notifications/first-admin-stale-marker`, {
    id: 'first-admin-stale-marker',
    userId: dashboardAdminUid,
    type: 'admin_rejection',
    title: 'FIRST-ADMIN-PRIVATE-TITLE',
    body: 'FIRST-ADMIN-PRIVATE-BODY',
    read: false,
    createdAt: '2026-10-08T17:00:00.000Z',
  });
  await client.wait(() =>
    document
      .querySelector('[data-testid="recent-activity"]')
      ?.innerText.includes('admin_rejection'),
  );
  await logout(client);
  assert.equal(await client.eval(`document.body.innerText.includes('admin_rejection')`), false);
  await login(client, 'user.step6c@example.test');
  await client.wait(
    () => location.pathname === '/access-denied' || !!document.querySelector('.error'),
  );
  assert.equal(
    await client.eval(`!!document.querySelector('[data-testid="pending-constats-card"]')`),
    false,
  );
  console.log('PASS non-admin dashboard route is denied without protected content');
  await client.navigate('/login');
  await client.wait(() => !!document.querySelector('form'));
  await login(client, 'admin2.step6c@example.test');
  await client.wait(() => location.pathname === '/app/constats');
  await client.navigate('/app/dashboard');
  await client.wait(() =>
    document
      .querySelector('[data-testid="recent-activity"]')
      ?.innerText.includes('insurance_change_approved'),
  );
  assert.equal(await client.eval(`document.body.innerText.includes('admin_rejection')`), false);
  console.log('PASS logout/account switch clears prior-admin dashboard activity');
  const unexpected = [...new Set(client.errors)].filter(
    (error) =>
      !error.includes('favicon.ico') && !error.includes('Missing or insufficient permissions'),
  );
  assert.deepEqual(unexpected, []);
  for (const privateValue of ['PRIVATE-BODY', 'PRIVATE-TITLE', 'PRIVATE-OLD'])
    assert.equal(JSON.stringify(client.errors).includes(privateValue), false);
  console.log('PASS browser console has no unexpected errors, stale values, or PII logging');
} finally {
  client?.close();
  chrome.kill();
  await sleep(500);
  rmSync(profileDirectory, { recursive: true, force: true });
}
