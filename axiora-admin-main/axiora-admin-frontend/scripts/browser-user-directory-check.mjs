import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

await import('./emulator-user-directory-check.mjs');

const browserPath = process.env.AXIORA_BROWSER_PATH;
if (!browserPath) throw new Error('AXIORA_BROWSER_PATH is required');
const projectId = 'demo-axiora-01';
const baseUrl = 'http://127.0.0.1:4200';
const debuggerPort = 9228;
const password = 'EmulatorOnly!234';
const profileDirectory = mkdtempSync(join(tmpdir(), 'axiora-users-browser-'));
const sleep = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

function encode(value) {
  if (value === null) return { nullValue: null };
  if (typeof value === 'number') return { integerValue: String(value) };
  return { stringValue: value };
}
async function seed(id, fields) {
  const response = await fetch(
    `http://127.0.0.1:8085/v1/projects/${projectId}/databases/(default)/documents/users/${id}`,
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
await seed('aaa-browser-complete', {
  uid: 'aaa-browser-complete',
  firstName: 'Amina',
  lastName: 'Browser',
  email: 'amina.browser@example.test',
  phone: '+216 20 000 009',
  insuranceNumber: 'INS-BROWSER-1',
  role: 'user',
  createdAt: '2026-10-08T12:00:00.000Z',
  privateSecret: 'PRIVATE-RAW-SECRET',
});
await seed('aab-browser-admin', {
  uid: 'aab-browser-admin',
  fullName: 'Browser Admin Fixture',
  role: 'admin',
});
await seed('aac-browser-malformed', {
  uid: 'wrong-browser-uid',
  fullName: 'Malformed Browser Fixture',
  role: 'superAdmin',
  privateSecret: 'PRIVATE-MALFORMED-SECRET',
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
async function debuggerPages() {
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

let client;
try {
  const pages = await debuggerPages();
  const page = pages.find((item) => item.type === 'page');
  assert.ok(page?.webSocketDebuggerUrl);
  client = new Cdp(page.webSocketDebuggerUrl);
  await client.connect();
  await client.navigate('/app/users/aac-browser-malformed');
  await client.wait(() => location.pathname === '/login');
  console.log('PASS unauthenticated direct user route redirects without protected content');
  await login(client, 'admin.step6a@example.test');
  await client.wait(() => location.pathname === '/app/constats');
  await client.navigate('/app/users');
  await client.wait(
    () =>
      document.body.innerText.includes('Amina Browser') &&
      !!document.querySelector('[data-testid="user-directory"]'),
  );
  console.log('PASS admin user directory renders canonical records');
  await client.eval(
    `(() => { const input = document.querySelector('[data-testid="user-search"]'); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, 'amina.browser'); input.dispatchEvent(new Event('input', { bubbles: true })); })()`,
  );
  await client.wait(() =>
    document.querySelector('[data-testid="user-count"]').textContent.trim().startsWith('1 sur'),
  );
  await client.eval(
    `(() => { const select = document.querySelector('[data-testid="role-filter"]'); Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, 'value').set.call(select, 'user'); select.dispatchEvent(new Event('change', { bubbles: true })); })()`,
  );
  await client.wait(() => document.body.innerText.includes('Amina Browser'));
  console.log('PASS search and role filter return safe results');
  await client.navigate('/app/users/aaa-browser-complete');
  await client.wait(() =>
    document.querySelector('[data-testid="user-detail"]').innerText.includes('INS-BROWSER-1'),
  );
  assert.equal(await client.eval(`document.body.innerText.includes('PRIVATE-RAW-SECRET')`), false);
  console.log('PASS canonical read-only user detail renders without raw fields');
  await client.send('Page.reload');
  await client.wait(() =>
    document.querySelector('[data-testid="user-detail"]')?.innerText.includes('INS-BROWSER-1'),
  );
  console.log('PASS refreshed detail restores auth and safely reloads');
  await client.navigate('/app/users/aac-browser-malformed');
  await client.wait(() => !!document.querySelector('[data-testid="malformed-warning"]'));
  assert.equal(
    await client.eval(`document.body.innerText.includes('PRIVATE-MALFORMED-SECRET')`),
    false,
  );
  await client.navigate('/app/users/does-not-exist');
  await client.wait(() => !!document.querySelector('[data-testid="user-not-found"]'));
  console.log('PASS malformed and missing records use safe states');
  await client.eval(
    `Array.from(document.querySelectorAll('button')).find((button) => button.textContent.includes('Se déconnecter'))?.click()`,
  );
  await client.wait(() => location.pathname === '/login');
  await client.navigate('/app/users/aaa-browser-complete');
  await client.wait(() => location.pathname === '/login');
  console.log('PASS logout clears data and protects direct user routes');
  await login(client, 'user.step6a@example.test');
  await client.wait(
    () => location.pathname === '/access-denied' || !!document.querySelector('.error'),
  );
  assert.equal(await client.eval(`!!document.querySelector('[data-testid="user-detail"]')`), false);
  console.log('PASS non-admin deep-link is denied without protected-content flash');
  const unexpected = [...new Set(client.errors)].filter((error) => !error.includes('favicon.ico'));
  assert.deepEqual(unexpected, []);
  assert.equal(JSON.stringify(client.errors).includes('PRIVATE-'), false);
  console.log('PASS browser console has no unexpected errors or PII logging');
} finally {
  client?.close();
  chrome.kill();
  await sleep(500);
  rmSync(profileDirectory, { recursive: true, force: true });
}
