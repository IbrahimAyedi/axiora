// Complete only the auth-expiration fixture and final consistency checks after preserved runs.
import assert from 'node:assert/strict';
import { readFile,writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { randomBytes,randomUUID,createHash } from 'node:crypto';
import { Pool } from 'pg';
import { sandbox,target,approval,loadManifest,verifyConnection,guardedPool } from './safety.mjs';
assert.equal(process.argv[2],'--authorized-task-5c2b');
const env={...process.env};for(const k of Object.keys(env))if(/^PG/i.test(k)||k==='DATABASE_URL')delete env[k];
const r=spawnSync('powershell.exe',['-NoProfile','-NonInteractive','-Command',
  '$s=ConvertTo-SecureString ([Console]::In.ReadToEnd().Trim()); [System.Net.NetworkCredential]::new("",$s).Password'],
  {input:await readFile(resolve(sandbox,'credentials.dpapi'),'utf8'),encoding:'utf8',windowsHide:true,env});
assert.equal(r.status,0);const creds=JSON.parse(r.stdout);
const manifest=await loadManifest(['--execute-isolated'],{...env,AXIORA_IT_APPROVAL:approval,
  AXIORA_IT_OPERATOR_PASSWORD:creds.operator,AXIORA_IT_APP_PASSWORD:creds.app,AXIORA_IT_AUTH_PASSWORD:creds.auth});
const pools=[];const pool=(user,password)=>{const p=new Pool({...target,user,password,ssl:false,
  options:'-c search_path=pg_catalog,public',connectionTimeoutMillis:3000,statement_timeout:5000});pools.push(p);return p;};
let app;
try {
  const operator=pool('axiora_it_operator',creds.operator);const c=await operator.connect();
  try { await verifyConnection(c,'axiora_it_operator',manifest,true); } finally {c.release();}
  const prior=await readFile(resolve(sandbox,'integration-continuation-results.txt'),'utf8');
  assert.ok(prior.includes('FAIL expired/revoked sessions and exactly two ordinary users'));
  for(const name of ['strict validation and sessions','PostgreSQL ACLs, checks, identity/version/history triggers and deferred FK/A',
    'concurrent PATCH serialization and SQL optimistic version conflict','noneditable submitted/final SQL fixtures, final parent/child guards',
    'real PostgreSQL error after partial writes rolls back whole aggregate']) assert.ok(prior.includes('PASS '+name));
  const users=(await operator.query('SELECT uid,email_normalized,role,auth_version FROM axiora.users ORDER BY email_normalized')).rows;
  assert.equal(users.length,2);assert.deepEqual(users.map(u=>u.email_normalized),['synthetic-a@axiora.invalid','synthetic-b@axiora.invalid']);
  assert.ok(users.every(u=>u.role==='user'));
  const tokens=[];
  for(const u of users){const token=randomBytes(32).toString('base64url');tokens.push(token);
    await operator.query(`INSERT INTO axiora.auth_sessions(id,user_uid,refresh_hash,family_id,expires_at,auth_version)
      VALUES($1,$2,$3,$1,clock_timestamp()+interval '1 hour',$4)`,[randomUUID(),u.uid,createHash('sha256').update(token).digest('hex'),u.auth_version]);}
  const business=guardedPool(pool('axiora_app',creds.app),'axiora_app',manifest);
  const authPool=guardedPool(pool('axiora_auth',creds.auth),'axiora_auth',manifest);
  const {createAuthService}=await import('../../dist/auth.js');
  const {createConstatService}=await import('../../dist/constats.js');
  const {buildAppWithAuth}=await import('../../dist/app.js');
  app=buildAppWithAuth({app:business,auth:authPool},createAuthService(authPool),{write(){}},createConstatService(business));
  const request=(method,url,token)=>app.inject({method,url,headers:{authorization:'Bearer '+token}});
  assert.equal((await request('GET','/constats',tokens[1])).statusCode,200);
  await operator.query("UPDATE axiora.auth_sessions SET expires_at=created_at+interval '1 millisecond' WHERE refresh_hash=$1",
    [createHash('sha256').update(tokens[1]).digest('hex')]);
  await new Promise(ok=>setTimeout(ok,10));
  assert.equal((await request('GET','/constats',tokens[1])).statusCode,401);
  assert.equal((await request('POST','/auth/logout',tokens[0])).statusCode,204);
  assert.equal((await request('GET','/constats',tokens[0])).statusCode,401);
  console.log('PASS expired/revoked sessions (constraint-valid fixture)');
  const counts=(await operator.query(`SELECT (SELECT count(*)::int FROM axiora.users) users,
    (SELECT count(*)::int FROM axiora.auth_sessions) sessions,(SELECT count(*)::int FROM axiora.constats) constats,
    (SELECT count(*)::int FROM axiora.constat_parties) parties,(SELECT count(*)::int FROM axiora.official_forms) forms,
    (SELECT count(*)::int FROM axiora.official_form_parties) form_parties,
    (SELECT count(*)::int FROM axiora.constat_revisions) revisions`)).rows[0];
  assert.equal(counts.users,2);assert.equal(counts.constats,5);assert.equal(counts.parties,10);
  assert.equal(counts.forms,5);assert.equal(counts.form_parties,10);assert.equal(counts.revisions,8);
  const broken=(await business.query(`SELECT count(*)::int AS n FROM axiora.constats c WHERE
    NOT EXISTS(SELECT 1 FROM axiora.constat_parties p WHERE p.owner_uid=c.owner_uid AND p.constat_id=c.id AND p.side='A' AND p.user_uid=c.owner_uid)
    OR NOT EXISTS(SELECT 1 FROM axiora.constat_revisions r WHERE r.owner_uid=c.owner_uid AND r.constat_id=c.id AND r.revision=c.current_revision)
    OR NOT EXISTS(SELECT 1 FROM axiora.official_forms f WHERE f.owner_uid=c.owner_uid AND f.constat_id=c.id)`)).rows[0].n;
  assert.equal(broken,0);
  assert.equal((await operator.query('SELECT count(*)::int n FROM axiora.constat_admin_decisions')).rows[0].n,0);
  console.log('PASS final consistency, exactly two ordinary users; all data retained');
  const result={completedWithHarnessCorrections:true,counts,brokenAggregates:broken,sourceConnections:0,retained:true};
  await writeFile(resolve(sandbox,'validation-final.json'),JSON.stringify(result,null,2),{flag:'wx'});
  await writeFile(resolve(sandbox,'integration-final-results.txt'),'PASS expired/revoked sessions\nPASS final consistency and exactly two ordinary users\n',{flag:'wx'});
} catch(e){console.error('FAIL final validation '+(e.code??'internal'));process.exitCode=1;}
finally{await app?.close();await Promise.all(pools.map(p=>p.end()));}
