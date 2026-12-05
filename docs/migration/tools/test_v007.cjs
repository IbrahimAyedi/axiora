// Offline security regressions. Never connects to PostgreSQL or executes a driver.
// node test_v007.cjs ABSOLUTE_PATH_TO_@libpg-query/parser
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const assert = require('node:assert/strict');
const {spawnSync} = require('node:child_process');
const pg = require(path.resolve(process.argv[2]));
const sqlDir = path.resolve(__dirname,'../sql');
const read = name => fs.readFileSync(path.join(sqlDir,name),'utf8');
const manifest = JSON.parse(read('manifest.json'));
const powershell = path.join(process.env.SystemRoot,'System32/WindowsPowerShell/v1.0/powershell.exe');
let checks = 0;
const passed = name => { checks++; console.log(`PASS: ${name}`); };
function prepare(args,dir=sqlDir,ok=true) {
  // Every invocation is forced to PrepareOnly; psql is never invoked.
  const result = spawnSync(powershell,['-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass',
    '-File',path.join(dir,'apply.ps1'),...args,'-PrepareOnly'],{encoding:'utf8',timeout:15000});
  if (!ok) { assert.notEqual(result.status,0); return; }
  assert.equal(result.status,0,result.stderr);
  const file = result.stdout.trim();
  assert(path.resolve(file).startsWith(path.resolve(os.tmpdir())+path.sep));
  const driver = fs.readFileSync(file,'utf8'); fs.unlinkSync(file);
  return driver;
}
function includes(driver) {
  return [...driver.matchAll(/^\\ir '([^']+)'/gm)].map(m=>path.basename(m[1]));
}
async function main() {
  const baseline = spawnSync('python',[path.join(__dirname,'build_support.py')],{encoding:'utf8'});
  assert.equal(baseline.status,0,baseline.stderr); passed('frozen V001-V006 bytes and all seven manifest hashes');
  const asts = [];
  for (const e of manifest) asts.push((await pg.parse(read(e.filename))).stmts.map(x=>x.stmt));
  const v007 = asts[6];
  assert.deepEqual(v007.map(x=>Object.keys(x)[0]),['DoStmt','GrantStmt','GrantStmt']);
  for (const {GrantStmt:g} of v007.slice(1)) {
    assert(!g.is_grant); assert.equal(g.behavior,'DROP_RESTRICT');
    assert.deepEqual(g.grantees.map(x=>x.RoleSpec.rolename),['axiora_app']);
    assert.deepEqual(g.objects.map(x=>[x.RangeVar.schemaname,x.RangeVar.relname]),[['axiora','users']]);
    assert.deepEqual(g.privileges.map(x=>x.AccessPriv.priv_name),['insert','update']);
  }
  passed('V007 contains only guarded, narrowly targeted REVOKEs; no data/role/auth ACL mutations');
  const users = asts[0].find(x=>x.CreateStmt?.relation.relname==='users').CreateStmt;
  const columns = users.tableElts.filter(x=>x.ColumnDef).map(x=>x.ColumnDef.colname);
  const revokes = v007[2].GrantStmt.privileges;
  for (const {AccessPriv:p} of revokes) assert.deepEqual(p.cols.map(x=>x.String.sval),columns);
  passed('column REVOKEs cover all actual users columns, including identity, role and auth state');

  // Evaluate the relevant GRANT/REVOKE AST, including a simulated stray column grant.
  const acl = new Map();
  function apply(stmt) {
    const g = stmt.GrantStmt;
    if (!g || g.objtype!=='OBJECT_TABLE' || g.targtype!=='ACL_TARGET_OBJECT') return;
    for (const obj of g.objects || []) {
      const table = obj.RangeVar?.relname; if (!table) continue;
      for (const {RoleSpec:r} of g.grantees) for (const {AccessPriv:p} of g.privileges || []) {
        const key = `${r.rolename}/${table}/${p.priv_name}`;
        const set = acl.get(key) || new Set(); acl.set(key,set);
        for (const col of p.cols ? p.cols.map(x=>x.String.sval) : ['*']) {
          if (g.is_grant) set.add(col); else set.delete(col);
        }
      }
    }
  }
  asts.slice(0,6).flat().forEach(apply);
  const snapshot = () => JSON.stringify([...acl].filter(([k])=>k.startsWith('axiora_auth/')).map(([k,v])=>[k,[...v]]));
  const authBefore = snapshot();
  assert(acl.get('axiora_app/users/insert').has('*'));
  for (const priv of ['insert','update']) for (const col of columns) acl.get(`axiora_app/users/${priv}`).add(col);
  v007.forEach(apply);
  for (const priv of ['insert','update']) assert.equal(acl.get(`axiora_app/users/${priv}`).size,0);
  assert.deepEqual([...acl.get('axiora_app/users/select')],['*']);
  assert.equal(snapshot(),authBefore);
  for (const [key,values] of acl) if (/^axiora_app\/(auth_|admin_mfa_)/.test(key)) assert.equal(values.size,0);
  passed('ACL simulation removes table AND stray column escalation grants, preserving SELECT and all auth grants');

  const driver = prepare(['-ApplyV007ToLocalDBAXIORA']);
  assert.deepEqual(includes(driver),['guard.sql','assert_v006.sql','V007__users_business_acl.sql','assert_v007.sql']);
  assert.equal((driver.match(/INSERT INTO axiora.schema_migrations/g)||[]).length,1);
  assert(driver.includes("VALUES (7,'V007__users_business_acl.sql'"));
  assert(driver.includes('count(*) FROM axiora.schema_migrations) <> 6'));
  for (const e of manifest.slice(0,6)) assert(driver.includes(`version = ${e.version} AND filename = '${e.filename}' AND sha256 = '${e.sha256}'`));
  assert(driver.indexOf('assert_v007.sql')<driver.indexOf('COMMIT;'));
  passed('V007 driver checks six exact ledger hashes, applies only V007, asserts before COMMIT');
  const verify = prepare(['-VerifyV007LocalDBAXIORA']);
  assert(verify.includes('BEGIN READ ONLY;'));
  assert(!verify.includes('INSERT INTO')); assert(!/V00[1-7]__/.test(includes(verify).join(' ')));
  assert(verify.includes('count(*) FROM axiora.schema_migrations) <> 7'));
  passed('verification driver is read-only and checks seven exact ledger entries');
  const legacy = prepare(['-ApplyV006ToLocalDBAXIORA']);
  assert.deepEqual(includes(legacy),['guard.sql','V006__auth_registration_acl.sql','assert_v006.sql']);
  assert(legacy.includes('count(*) FROM axiora.schema_migrations) <> 5'));
  passed('legacy V006 mode stays separate and requires V001-V005');
  const empty = prepare(['-ApplyToEmptyLocalDBAXIORA']);
  assert(empty.indexOf('Expected empty database') < empty.indexOf('V001__identity_profiles.sql'));
  passed('explicit bootstrap checks an empty database before any migration');
  prepare([],sqlDir,false);
  prepare(['-ApplyV007ToLocalDBAXIORA','-ApplyToEmptyLocalDBAXIORA'],sqlDir,false);
  prepare(['-ApplyV007ToLocalDBAXIORA','-VerifyV007LocalDBAXIORA'],sqlDir,false);
  passed('missing/conflicting modes fail closed without connecting');

  const fixture = fs.mkdtempSync(path.join(os.tmpdir(),'axiora-v007-regression-'));
  try {
    for (const name of ['apply.ps1','manifest.json',...manifest.map(x=>x.filename)]) fs.copyFileSync(path.join(sqlDir,name),path.join(fixture,name));
    const changed = structuredClone(manifest); changed[0].sha256 = '0'.repeat(64);
    fs.writeFileSync(path.join(fixture,'manifest.json'),JSON.stringify(changed));
    prepare(['-ApplyV007ToLocalDBAXIORA'],fixture,false);
    fs.writeFileSync(path.join(fixture,'manifest.json'),JSON.stringify(manifest));
    fs.appendFileSync(path.join(fixture,manifest[6].filename),'\n-- deliberate test-fixture corruption\n');
    prepare(['-ApplyV007ToLocalDBAXIORA'],fixture,false);
    passed('changed historical manifest hash or changed V007 bytes prevents driver preparation');
  } finally {
    assert(path.resolve(fixture).startsWith(path.resolve(os.tmpdir())+path.sep+'axiora-v007-regression-'));
    fs.rmSync(fixture,{recursive:true});
  }
  console.log(`PASS: ${checks} offline security regression groups. No database connection or SQL execution.`);
}
main().catch(e=>{console.error(e.stack);process.exitCode=1;});
