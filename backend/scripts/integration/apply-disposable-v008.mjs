import assert from 'node:assert/strict';
import { writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { load,secrets,rawPool,identity,home } from './disposable-safety.mjs';
import { prepareV008Driver } from './v008-plan.mjs';
assert.deepEqual(process.argv.slice(2),['--execute-disposable-v008']);
const pools=[];let stage='identity';const checks=[];
try {
  const m=await load();const passwords=await secrets();
  const operator=rawPool('axiora_disposable_operator',passwords.operator);pools.push(operator);
  await identity(operator,'axiora_disposable_operator',m,true);
  const owner=rawPool('axiora_owner',passwords.owner);pools.push(owner);
  const plan=await prepareV008Driver({...m.target,...m, ...m.target});
  assert(plan.sql.split('\n')[0].includes('ON_ERROR_STOP'));
  const sql=plan.sql.split('\n').slice(1).join('\n');
  const c=await owner.connect();
  try {
    await identity(c,'axiora_owner',m);await identity(operator,'axiora_disposable_operator',m,true);
    const count=Number((await c.query('SELECT count(*) FROM axiora.schema_migrations')).rows[0].count);
    if(count===7) {
      stage='divergent-table-refusal';
      await c.query('BEGIN');await c.query('CREATE TABLE axiora.constat_response_idempotency(divergent boolean)');
      await assert.rejects(c.query(sql),e=>e.code==='P0001' && /divergent/.test(e.message));
      await c.query('ROLLBACK');
      assert.equal((await c.query("SELECT to_regclass('axiora.constat_response_idempotency') name")).rows[0].name,null);
      checks.push('divergent table refused; transaction fully rolled back');
      stage='apply-V008';await identity(operator,'axiora_disposable_operator',m,true);await c.query(sql);
    } else assert.equal(count,8,'Unexpected migration history');
    stage='history-and-ACL';
    const history=(await c.query('SELECT version,filename,sha256 FROM axiora.schema_migrations ORDER BY version')).rows;
    assert.equal(history.length,8);assert.equal(history[7].sha256,plan.checksum);
    assert.deepEqual(history.slice(0,7),m.sourceMigrations);
    const acl=(await c.query(`SELECT has_table_privilege('axiora_app','axiora.constat_response_idempotency','SELECT') app_select,
      has_table_privilege('axiora_app','axiora.constat_response_idempotency','INSERT') app_insert,
      has_table_privilege('axiora_app','axiora.constat_response_idempotency','UPDATE,DELETE,TRUNCATE') app_forbidden,
      has_any_column_privilege('axiora_auth','axiora.constat_response_idempotency','SELECT,INSERT,UPDATE,REFERENCES') auth_forbidden`)).rows[0];
    assert.deepEqual(acl,{app_select:true,app_insert:true,app_forbidden:false,auth_forbidden:false});checks.push('V008 history/checksum and effective ACL match');
    stage='replay-refusal';await assert.rejects(c.query(sql),e=>e.code==='P0001'&&/already recorded/.test(e.message));await c.query('ROLLBACK');
    checks.push('second application refused without replay');
    await writeFile(resolve(home,'v008-results.json'),JSON.stringify({status:'PASS',identity:m.target,systemIdentifier:m.systemIdentifier,checksum:plan.checksum,history,acl,checks},null,2));
    console.log('V008 PASS: '+checks.join('; '));
  }finally{await c.query('ROLLBACK').catch(()=>{});c.release();}
}catch(e){console.error('V008 FAIL at '+stage+'; code '+(e.code??e.name)+'; private details suppressed');process.exitCode=1;}
finally{await Promise.all(pools.map(p=>p.end()));}
