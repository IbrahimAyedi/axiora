import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const browserPath = process.env.AXIORA_BROWSER_PATH;
if (!browserPath) throw new Error('AXIORA_BROWSER_PATH is required');

const baseUrl = 'http://127.0.0.1:4200';
const debuggerPort = 9223;
const profileDirectory = mkdtempSync(join(tmpdir(), 'axiora-browser-'));
const browserProcess = spawn(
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

async function waitForDebugger() {
  for (let attempt = 0; attempt < 60; attempt += 1) {
    try {
      const response = await fetch(`http://127.0.0.1:${debuggerPort}/json/list`);
      if (response.ok) return response.json();
    } catch {
      // Browser is still starting.
    }
    await sleep(100);
  }
  throw new Error('Browser DevTools endpoint did not start');
}

class CdpClient {
  constructor(url) {
    this.socket = new WebSocket(url);
    this.nextId = 1;
    this.pending = new Map();
    this.errors = [];
    this.messages = [];
  }

  async connect() {
    await new Promise((resolve, reject) => {
      this.socket.addEventListener('open', resolve, { once: true });
      this.socket.addEventListener('error', reject, { once: true });
    });
    this.socket.addEventListener('message', (event) => this.handleMessage(event.data));
    await Promise.all([
      this.send('Page.enable'),
      this.send('Runtime.enable'),
      this.send('Log.enable'),
      this.send('Network.enable'),
    ]);
  }

  handleMessage(raw) {
    const message = JSON.parse(raw);
    if (message.id) {
      const pending = this.pending.get(message.id);
      if (!pending) return;
      this.pending.delete(message.id);
      if (message.error) pending.reject(new Error(message.error.message));
      else pending.resolve(message.result);
      return;
    }

    if (message.method === 'Runtime.exceptionThrown') {
      this.errors.push(`exception: ${message.params.exceptionDetails.text}`);
    }
    if (message.method === 'Runtime.consoleAPICalled') {
      const text = message.params.args.map((arg) => arg.value ?? arg.description ?? '').join(' ');
      this.messages.push(`${message.params.type}: ${text}`);
      if (message.params.type === 'error') this.errors.push(`console: ${text}`);
    }
    if (message.method === 'Log.entryAdded' && message.params.entry.level === 'error') {
      this.errors.push(`log: ${message.params.entry.text}`);
    }
    if (
      message.method === 'Network.loadingFailed' &&
      !message.params.canceled &&
      message.params.errorText !== 'net::ERR_ABORTED'
    ) {
      this.errors.push(`network: ${message.params.errorText}`);
    }
  }

  send(method, params = {}) {
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.socket.send(JSON.stringify({ id, method, params }));
    });
  }

  async evaluate(expression) {
    const result = await this.send('Runtime.evaluate', {
      expression,
      awaitPromise: true,
      returnByValue: true,
    });
    if (result.exceptionDetails) {
      throw new Error(result.exceptionDetails.text);
    }
    return result.result.value;
  }

  async navigate(path) {
    await this.send('Page.navigate', { url: `${baseUrl}${path}` });
    await this.waitFor(() => document.readyState === 'complete');
  }

  async reload() {
    await this.send('Page.reload', { ignoreCache: true });
    await this.waitFor(() => document.readyState === 'complete');
  }

  async waitFor(predicate, timeoutMilliseconds = 15000) {
    const source = `Boolean((${predicate.toString()})())`;
    const startedAt = Date.now();
    while (Date.now() - startedAt < timeoutMilliseconds) {
      if (await this.evaluate(source)) return;
      await sleep(100);
    }
    throw new Error(`Timed out waiting for browser condition: ${predicate}`);
  }

  close() {
    this.socket.close();
  }
}

async function login(client, email) {
  await client.evaluate(`(() => {
    const setValue = (selector, value) => {
      const input = document.querySelector(selector);
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
      setter.call(input, value);
      input.dispatchEvent(new Event('input', { bubbles: true }));
      input.dispatchEvent(new Event('change', { bubbles: true }));
    };
    setValue('input[type="email"]', ${JSON.stringify(email)});
    setValue('input[type="password"]', 'EmulatorOnly!234');
    document.querySelector('button[type="submit"]').click();
  })()`);
}

let client;
try {
  const pages = await waitForDebugger();
  const page = pages.find((candidate) => candidate.type === 'page');
  assert.ok(page?.webSocketDebuggerUrl, 'No debuggable page found');
  client = new CdpClient(page.webSocketDebuggerUrl);
  await client.connect();

  await client.navigate('/login');
  await client.waitFor(() => location.pathname === '/login' && !!document.querySelector('form'));
  client.errors.length = 0;

  await login(client, 'admin.step1@example.test');
  await client.waitFor(
    () =>
      location.pathname === '/app/constats' &&
      document.body.innerText.includes('Constats acceptés'),
  );
  console.log('PASS browser admin login and protected shell');

  await client.reload();
  await client.waitFor(
    () =>
      location.pathname === '/app/constats' &&
      document.body.innerText.includes('Constats acceptés'),
  );
  console.log('PASS hard refresh restores admin session without redirect loop');

  await client.navigate('/app');
  await client.waitFor(
    () =>
      location.pathname === '/app/constats' &&
      document.body.innerText.includes('Constats acceptés'),
  );
  console.log('PASS authenticated /app deep link');

  await client.evaluate(`Array.from(document.querySelectorAll('button'))
    .find((button) => button.textContent.includes('Se déconnecter')).click()`);
  await client.waitFor(() => location.pathname === '/login');
  await client.navigate('/app');
  await client.waitFor(() => location.pathname === '/login');
  console.log('PASS unauthenticated /app deep link redirects to /login');

  await client.evaluate(`window.__axioraProtectedShellSeen = false;
    window.__axioraObserver = new MutationObserver(() => {
      if (document.querySelector('.shell')) window.__axioraProtectedShellSeen = true;
    });
    window.__axioraObserver.observe(document.documentElement, { childList: true, subtree: true });`);
  await login(client, 'user.step1@example.test');
  await client.waitFor(
    () =>
      location.pathname === '/access-denied' ||
      !!document.querySelector('.error')?.textContent.trim(),
  );
  const nonAdminState = await client.evaluate(`({
    path: location.pathname,
    error: document.querySelector('.error')?.textContent.trim() ?? null,
  })`);
  console.log(`INFO non-admin denial state: ${JSON.stringify(nonAdminState)}`);
  assert.equal(await client.evaluate('window.__axioraProtectedShellSeen'), false);
  if (nonAdminState.path !== '/access-denied') {
    await client.navigate('/app');
    await client.waitFor(
      () => location.pathname === '/access-denied' || location.pathname === '/login',
    );
  }
  assert.equal(
    await client.evaluate("document.body.innerText.includes('Constats acceptés')"),
    false,
  );
  console.log('PASS non-admin denied with no protected shell flash');

  if (await client.evaluate("location.pathname === '/access-denied'")) {
    await client.evaluate(`Array.from(document.querySelectorAll('button'))
      .find((button) => button.textContent.includes('Retour à la connexion')).click()`);
    await client.waitFor(() => location.pathname === '/login');
  }
  await login(client, 'missing.step1@example.test');
  await client.waitFor(
    () =>
      location.pathname === '/access-denied' ||
      !!document.querySelector('.error')?.textContent.trim(),
  );
  const missingProfileState = await client.evaluate(`({
    path: location.pathname,
    error: document.querySelector('.error')?.textContent.trim() ?? null,
  })`);
  console.log(`INFO missing-profile denial state: ${JSON.stringify(missingProfileState)}`);
  if (missingProfileState.path !== '/access-denied') {
    await client.navigate('/app');
    await client.waitFor(
      () => location.pathname === '/access-denied' || location.pathname === '/login',
    );
  }
  assert.equal(
    await client.evaluate("document.body.innerText.includes('Constats acceptés')"),
    false,
  );
  console.log('PASS missing-profile user denied');

  if (await client.evaluate("location.pathname === '/access-denied'")) {
    await client.evaluate(`Array.from(document.querySelectorAll('button'))
      .find((button) => button.textContent.includes('Retour à la connexion')).click()`);
    await client.waitFor(() => location.pathname === '/login');
  }
  await login(client, 'admin.step1@example.test');
  await client.waitFor(() => location.pathname === '/app/constats');
  await client.evaluate(`Array.from(document.querySelectorAll('button'))
    .find((button) => button.textContent.includes('Se déconnecter')).click()`);
  await client.waitFor(() => location.pathname === '/login');
  await client.navigate('/app');
  await client.waitFor(() => location.pathname === '/login');
  console.log('PASS logout clears session and protects /app');

  const relevantErrors = [...new Set(client.errors)].filter(
    (error) =>
      !error.includes('favicon.ico') &&
      !error.includes('net::ERR_CONNECTION_REFUSED') &&
      !error.includes('WebSocket connection'),
  );
  assert.deepEqual(relevantErrors, []);
  console.log('PASS browser console has no relevant errors');
} finally {
  client?.close();
  browserProcess.kill();
  await sleep(500);
  rmSync(profileDirectory, { recursive: true, force: true });
}
