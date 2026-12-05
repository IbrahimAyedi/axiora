// Integration tests for Evidence, Signatures, Submission A→B, Notifications
// BLOCKED: These tests are NOT ISOLATED and MUST NOT RUN on the historical cluster 55439
// 
// PROBLEM IDENTIFIED BY INDEPENDENT AUDIT:
// - Tests create real auth_sessions and write data to constats, evidence_files, constat_parties
// - Routes use their own pool connections and internal transactions
// - External BEGIN/ROLLBACK wrapper cannot control route-internal transactions
// - No cleanup mechanism for partial failures, timeouts, or crashes
// - Historical fixtures (synthetic-a, synthetic-b) would be polluted
// - Risk of data corruption in protected cluster
//
// REQUIRED BEFORE ENABLING:
// 1. Isolate each test with transaction-level rollback covering ALL writes
// 2. Mock Evidence filesystem operations or use isolated temp directory per test
// 3. Ensure party B association does not modify axiora.constat_parties permanently
// 4. Implement robust cleanup for auth_sessions, notifications, and all test artifacts
// 5. Prove isolation with simulated crash/timeout scenarios
// 6. Validate no residual data after rollback
//
// ALTERNATIVE APPROACH:
// - Use dedicated disposable test cluster separate from 55439
// - OR mock HTTP layer entirely without real database writes
// - OR run against fresh database that is destroyed after tests
//
// DO NOT REMOVE THIS BLOCK WITHOUT APPROVAL

throw new Error('NEW ENDPOINTS TESTS BLOCKED: NOT ISOLATED - SEE AUDIT REPORT');

import assert from 'node:assert/strict';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { Pool } from 'pg';
import { readFile, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { target, sandbox, loadManifest, guardedPool } from './safety.mjs';

async function main() {
  const manifest = await loadManifest(process.argv.slice(2), process.env);
  const runId = randomUUID();
  let passed = 0;
  const raw = [];
  let app;
  
  const make = (role, password) => {
    const pool = new Pool({
      ...target, user: role, password, max: 6, ssl: false,
      options: '-c search_path=pg_catalog,public',
      connectionTimeoutMillis: 3000, statement_timeout: 5000, idle_in_transaction_session_timeout: 15000,
      application_name: 'axiora-new-endpoints-it'
    });
    raw.push(pool);
    return pool;
  };
  
  const operator = guardedPool(make('axiora_it_operator', process.env.AXIORA_IT_OPERATOR_PASSWORD), 'axiora_it_operator', manifest, true);
  
  try {
    const control = await operator.connect();
    try {
      // Verify historical fixtures exist
      const users = await control.query('SELECT uid, email_normalized FROM axiora.users ORDER BY email_normalized');
      assert.equal(users.rowCount, 2);
      assert.deepEqual(users.rows.map(u => u.email_normalized), ['synthetic-a@axiora.invalid', 'synthetic-b@axiora.invalid']);
    } finally {
      control.release();
    }
    
    const business = guardedPool(make('axiora_app', process.env.AXIORA_IT_APP_PASSWORD), 'axiora_app', manifest, false, () => operator.query('SELECT 1'));
    const authPool = guardedPool(make('axiora_auth', process.env.AXIORA_IT_AUTH_PASSWORD), 'axiora_auth', manifest, false, () => operator.query('SELECT 1'));
    
    const { createAuthService } = await import('../../dist/auth.js');
    const { createConstatService } = await import('../../dist/constats.js');
    const { buildAppWithAuth } = await import('../../dist/app.js');
    const { createProfileService } = await import('../../dist/profiles.js');
    const { createEvidenceService } = await import('../../dist/evidence.js');
    const { createWorkflowService } = await import('../../dist/workflow.js');
    
    const auth = createAuthService(authPool);
    const constats = createConstatService(business);
    const profiles = createProfileService(business);
    const evidence = createEvidenceService(authPool, resolve(sandbox, 'evidence-test'));
    const workflow = createWorkflowService(authPool);
    
    app = buildAppWithAuth(
      { app: business, auth: authPool },
      auth,
      { write() {} },
      constats,
      profiles,
      evidence,
      workflow
    );
    
    const request = async (method, url, token, payload, match = 'auto') => {
      if (method === 'PATCH' && match === 'auto' && token) {
        const current = await app.inject({ method: 'GET', url, headers: { authorization: `Bearer ${token}` } });
        match = current.headers.etag ?? null;
      }
      return app.inject({
        method,
        url,
        headers: {
          ...(token ? { authorization: `Bearer ${token}` } : {}),
          ...(method === 'PATCH' && match !== null && match !== undefined && match !== 'auto' ? { 'if-match': match } : {})
        },
        ...(payload === undefined ? {} : { payload })
      });
    };
    
    const check = async (name, fn) => {
      try {
        await fn();
        passed++;
        process.stdout.write(`PASS ${name}\n`);
      } catch (e) {
        process.stderr.write(`FAIL ${name}\n`);
        throw e;
      }
    };
    
    // Create test sessions
    const accounts = [];
    const users = await operator.query('SELECT uid, email_normalized, role, auth_version FROM axiora.users ORDER BY email_normalized');
    for (const user of users.rows) {
      const token = randomBytes(32).toString('base64url');
      await operator.query(
        `INSERT INTO axiora.auth_sessions(id, user_uid, refresh_hash, family_id, expires_at, auth_version)
         VALUES($1, $2, $3, $4, clock_timestamp() + interval '1 hour', $5)`,
        [randomUUID(), user.uid, createHash('sha256').update(token).digest('hex'), runId, user.auth_version]
      );
      accounts.push({ uid: user.uid, token });
    }
    
    const [a, b] = accounts;
    let draftId;
    
    // Test 1: Evidence upload
    await check('Evidence: upload valid JPEG for draft constat', async () => {
      // Create a draft constat
      const draft = await request('POST', '/constats', a.token, { notes: `evidence-test-${runId}` });
      assert.equal(draft.statusCode, 201);
      draftId = draft.json().constat.id;
      
      // Create minimal valid JPEG
      const jpeg = Buffer.from([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46]);
      const base64 = jpeg.toString('base64');
      
      const upload = await request('POST', `/constats/${draftId}/evidence`, a.token, {
        scanId: `scan-${randomUUID()}`,
        scanType: 'vehicle_photo',
        purpose: 'photo',
        position: 0,
        contentType: 'image/jpeg',
        base64
      });
      
      assert.equal(upload.statusCode, 201);
      assert.equal(upload.json().evidence.version, 1);
      assert.equal(upload.json().evidence.storageProvider, 'local');
    });
    
    // Test 2: Evidence read
    await check('Evidence: read uploaded JPEG', async () => {
      const scanId = `scan-read-${randomUUID()}`;
      const jpeg = Buffer.from([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46]);
      
      await request('POST', `/constats/${draftId}/evidence`, a.token, {
        scanId,
        scanType: 'vehicle_photo',
        purpose: 'photo',
        position: 1,
        contentType: 'image/jpeg',
        base64: jpeg.toString('base64')
      });
      
      const read = await request('GET', `/constats/${draftId}/evidence/${scanId}`, a.token);
      assert.equal(read.statusCode, 200);
      assert.equal(read.headers['content-type'], 'image/jpeg');
    });
    
    // Test 3: Signature validation
    await check('Workflow: signature points validation', async () => {
      const validPoints = [
        { x: 0.1, y: 0.2 },
        { x: 0.3, y: 0.4, startsStroke: true },
        { x: 0.5, y: 0.6 }
      ];
      
      const sign = await request('POST', `/constats/${draftId}/signature`, a.token, {
        side: 'A',
        points: validPoints,
        revision: 0
      });
      
      assert.equal(sign.statusCode, 200);
      
      // Verify signature stored
      const stored = await business.query(
        `SELECT signature FROM axiora.official_form_parties WHERE owner_uid = $1 AND constat_id = $2 AND side = 'A'`,
        [a.uid, draftId]
      );
      assert.ok(stored.rows[0].signature.length > 0);
    });
    
    // Test 4: Submission workflow
    await check('Workflow: submit constat A→B', async () => {
      // Create fresh draft
      const draft = await request('POST', '/constats', a.token, {
        notes: `submit-test-${runId}`,
        official_form: {
          party_a: { driver_first_name: 'Test A' },
          party_b: { plate_number: 'TEST-B' }
        }
      });
      const submitId = draft.json().constat.id;
      
      // Sign as party A
      await request('POST', `/constats/${submitId}/signature`, a.token, {
        side: 'A',
        points: [{ x: 0.5, y: 0.5 }],
        revision: 0
      });
      
      // Submit
      const submit = await request('POST', `/constats/${submitId}/submit`, a.token, {
        idempotencyKey: `submit-${randomUUID()}`
      });
      
      assert.equal(submit.statusCode, 200);
      
      // Verify status changed
      const status = await business.query(
        'SELECT status, approval_status FROM axiora.constats WHERE owner_uid = $1 AND id = $2',
        [a.uid, submitId]
      );
      assert.equal(status.rows[0].status, 'submitted');
      assert.equal(status.rows[0].approval_status, 'pending');
    });
    
    // Test 5: Notification creation
    await check('Workflow: notification created on submission', async () => {
      // Link party B to constat
      const draft = await request('POST', '/constats', a.token, {
        notes: `notify-test-${runId}`,
        official_form: {
          party_a: { driver_first_name: 'Test A' },
          party_b: { plate_number: 'TEST-B' }
        }
      });
      const notifyId = draft.json().constat.id;
      
      // Set party B
      await business.query(
        `UPDATE axiora.constat_parties SET user_uid = $3 WHERE owner_uid = $1 AND constat_id = $2 AND side = 'B'`,
        [a.uid, notifyId, b.uid]
      );
      
      // Sign and submit
      await request('POST', `/constats/${notifyId}/signature`, a.token, {
        side: 'A',
        points: [{ x: 0.5, y: 0.5 }],
        revision: 0
      });
      
      await request('POST', `/constats/${notifyId}/submit`, a.token, {
        idempotencyKey: `notify-${randomUUID()}`
      });
      
      // Verify notification exists
      const notifications = await request('GET', '/notifications', b.token);
      assert.equal(notifications.statusCode, 200);
      // Should have at least one notification
      assert.ok(notifications.json().notifications.length > 0);
    });
    
    // Test 6: Party B response
    await check('Workflow: party B acceptance', async () => {
      // Create and submit constat
      const draft = await request('POST', '/constats', a.token, {
        notes: `response-test-${runId}`,
        official_form: {
          party_a: { driver_first_name: 'Test A' },
          party_b: { plate_number: 'TEST-B' }
        }
      });
      const responseId = draft.json().constat.id;
      
      // Set party B
      await business.query(
        `UPDATE axiora.constat_parties SET user_uid = $3 WHERE owner_uid = $1 AND constat_id = $2 AND side = 'B'`,
        [a.uid, responseId, b.uid]
      );
      
      // Submit as A
      await request('POST', `/constats/${responseId}/signature`, a.token, {
        side: 'A',
        points: [{ x: 0.5, y: 0.5 }],
        revision: 0
      });
      await request('POST', `/constats/${responseId}/submit`, a.token, {
        idempotencyKey: `response-${randomUUID()}`
      });
      
      // Accept as B
      const response = await request('POST', `/constats/${responseId}/response`, b.token, {
        decision: 'accepted',
        idempotencyKey: `accept-${randomUUID()}`
      });
      
      assert.equal(response.statusCode, 200);
      
      // Verify approval status
      const status = await business.query(
        'SELECT approval_status FROM axiora.constats WHERE owner_uid = $1 AND id = $2',
        [a.uid, responseId]
      );
      assert.equal(status.rows[0].approval_status, 'accepted');
    });
    
    // Test 7: Idempotency
    await check('Workflow: submission idempotency', async () => {
      const draft = await request('POST', '/constats', a.token, {
        notes: `idempotency-test-${runId}`,
        official_form: {
          party_a: { driver_first_name: 'Test A' },
          party_b: { plate_number: 'TEST-B' }
        }
      });
      const idempotentId = draft.json().constat.id;
      
      await request('POST', `/constats/${idempotentId}/signature`, a.token, {
        side: 'A',
        points: [{ x: 0.5, y: 0.5 }],
        revision: 0
      });
      
      const key = `idempotent-${randomUUID()}`;
      const first = await request('POST', `/constats/${idempotentId}/submit`, a.token, {
        idempotencyKey: key
      });
      
      // Retry with same key
      const second = await request('POST', `/constats/${idempotentId}/submit`, a.token, {
        idempotencyKey: key
      });
      
      assert.equal(first.statusCode, 200);
      assert.equal(second.statusCode, 200);
      
      // Verify only one submission
      const count = await business.query(
        'SELECT count(*)::int AS total FROM axiora.constats WHERE owner_uid = $1 AND id = $2 AND status = $3',
        [a.uid, idempotentId, 'submitted']
      );
      assert.equal(count.rows[0].total, 1);
    });
    
    // Test 8: Evidence isolation
    await check('Evidence: party B cannot access party A evidence', async () => {
      const scanId = `isolation-${randomUUID()}`;
      const jpeg = Buffer.from([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46]);
      
      await request('POST', `/constats/${draftId}/evidence`, a.token, {
        scanId,
        scanType: 'vehicle_photo',
        purpose: 'photo',
        position: 2,
        contentType: 'image/jpeg',
        base64: jpeg.toString('base64')
      });
      
      const forbidden = await request('GET', `/constats/${draftId}/evidence/${scanId}`, b.token);
      assert.equal(forbidden.statusCode, 404);
    });
    
    await writeFile(
      resolve(sandbox, `new-endpoints-${runId}.json`),
      JSON.stringify({ runId, passed, failed: 0, target, timestamp: new Date().toISOString() }, null, 2),
      { flag: 'wx' }
    );
    
    process.stdout.write(`\nNEW ENDPOINTS: ${passed} PASS / 0 FAIL\n`);
    process.stdout.write(`Run ID: ${runId}\n`);
  } finally {
    if (app) await app.close();
    await Promise.all(raw.map(p => p.end()));
  }
}

main().catch(error => {
  const code = typeof error.code === 'string' && /^[A-Z0-9_]+$/.test(error.code) ? error.code : 'internal';
  process.stderr.write(`FAIL new endpoints integration (${code})\n`);
  for (const line of String(error.stack ?? '').split('\n').slice(1)) {
    if (/^\s+at /.test(line)) process.stderr.write(line + '\n');
  }
  process.exitCode = 1;
});
