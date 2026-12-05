// 55440 read-only inspection only. No service management, writes, migrations or account output.
import assert from 'node:assert/strict';
import { writeFile,readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { randomUUID,createHash } from 'node:crypto';
import { Pool } from 'pg';
import { checkFiles,credentials,verifyPhysical,target,root,cluster } from './flutter-e2e-safety.mjs';
import { physical,control } from '../integration/disposable-safety.mjs';
assert.deepEqual(process.argv.slice(2),['--inspect-55440-readonly']);
let pool,c;
try {
 const m=await checkFiles();await physical(cluster);assert.equal(control(cluster),m.systemIdentifier);
 const secret=await credentials();pool=new Pool({...target,user:'axiora_e2e_operator',password:secret.operator,max:1,ssl:false,
   options:'-c default_transaction_read_only=on -c search_path=pg_catalog,public',connectionTimeoutMillis:3000,statement_timeout:8000,application_name:'axiora-contract-preflight-readonly'});
 c=await pool.connect();await c.query('BEGIN READ ONLY');await c.query("SET LOCAL statement_timeout='8s'");
 const id=await verifyPhysical(c,target.database,m.systemIdentifier);
 assert.equal((await c.query('SHOW transaction_read_only')).rows[0].transaction_read_only,'on');
 assert.deepEqual((await c.query('SELECT marker FROM axiora_e2e.identity')).rows,[{marker:m.marker}]);
 const history=(await c.query('SELECT version,filename,sha256 FROM axiora.schema_migrations ORDER BY version')).rows;
 const sources=JSON.parse(await readFile(resolve(root,'docs/migration/sql/manifest.json'),'utf8'));
 const hashesMatch=history.length===7 && history.every((e,i)=>e.version===sources[i].version&&e.sha256===sources[i].sha256&&e.filename===sources[i].filename);
 for(const e of sources)assert.equal(createHash('sha256').update(await readFile(resolve(root,'docs/migration/sql',e.filename))).digest('hex'),e.sha256);
 const icu=(await c.query(`SELECT collname,collversion,pg_collation_actual_version(oid) actual FROM pg_collation WHERE collname='und-x-icu'`)).rows;
 const chars=[9,10,11,12,13,32,160,5760,8192,8193,8194,8195,8196,8197,8198,8199,8200,8201,8202,8232,8233,8239,8287,12288,65279].map(n=>`chr(${n})`).join('||');
 const canon=column=>`upper(btrim(${column},${chars}) COLLATE pg_catalog."und-x-icu") COLLATE "C"`;
 const counts=(await c.query(`SELECT (SELECT count(*)::int FROM axiora.users) users,
   (SELECT count(*)::int FROM axiora.insurance_user_links) registry_links,
   (SELECT count(*)::int FROM axiora.insurance_user_links WHERE status='active') active_links,
   (SELECT count(*)::int FROM (SELECT ${canon('normalized_number')} FROM axiora.insurance_user_links GROUP BY 1 HAVING count(*)>1) d) canonical_collisions,
   (SELECT count(*)::int FROM axiora.insurance_user_links l JOIN axiora.users u ON u.uid=l.owner_uid WHERE l.status='active' AND (u.role<>'user' OR u.account_status<>'active')) ineligible_linked_accounts,
   (SELECT count(*)::int FROM (SELECT ${canon('contract_number')} FROM axiora.insurance_profiles WHERE length(btrim(coalesce(contract_number,'')))>0 GROUP BY 1 HAVING count(DISTINCT owner_uid)>1) d) cross_owner_profile_collisions,
   (SELECT count(DISTINCT p.owner_uid)::int FROM axiora.insurance_profiles p WHERE length(btrim(coalesce(p.contract_number,'')))>0 AND NOT EXISTS
      (SELECT 1 FROM axiora.insurance_user_links l WHERE l.owner_uid=p.owner_uid AND l.status='active' AND ${canon('l.normalized_number')}=${canon('p.contract_number')})) profile_owners_without_matching_active_link`)).rows[0];
 const normalization=(await c.query(`SELECT normalized_number,${canon('normalized_number')} canonical FROM axiora.insurance_user_links`)).rows;
 const normalizationDifferences=normalization.filter(r=>r.normalized_number.trim().toUpperCase()!==r.canonical).length;
 const structure=(await c.query(`SELECT to_regclass('axiora.constat_response_idempotency') v008_table,
   to_regclass('axiora.insurance_contract_canonical_uq') canonical_index,
   (SELECT count(*)::int FROM pg_constraint WHERE connamespace='axiora'::regnamespace AND NOT convalidated) unvalidated_constraints,
   (SELECT count(*)::int FROM pg_trigger WHERE tgrelid IN ('axiora.constats'::regclass,'axiora.constat_parties'::regclass,'axiora.official_form_parties'::regclass) AND tgenabled<>'O') disabled_triggers,
   has_any_column_privilege('axiora_auth','axiora.insurance_user_links','SELECT,INSERT,UPDATE,REFERENCES') auth_registry_access,
   has_table_privilege('axiora_app','axiora.insurance_user_links','SELECT') app_registry_read`)).rows[0];
 const requiredColumns={users:['uid','role','account_status'],insurance_user_links:['normalized_number','original_number','owner_uid','status','replaced_by','changed_by_request_id','changed_at'],constats:['owner_uid','id','current_revision','status','version','target_insurance_number'],constat_parties:['owner_uid','constat_id','side','user_uid','target_insurance_snapshot']};
 const missingColumns=[];
 for(const [table,columns] of Object.entries(requiredColumns)) {
   const found=(await c.query('SELECT attname FROM pg_attribute WHERE attrelid=to_regclass($1) AND attnum>0 AND NOT attisdropped',['axiora.'+table])).rows.map(r=>r.attname);
   for(const column of columns)if(!found.includes(column))missingColumns.push(table+'.'+column);
 }
 const compatibility=(await c.query(`SELECT to_regprocedure('axiora.immutable_row()') immutable_history_function,
   has_column_privilege('axiora_app','axiora.users','role','UPDATE') app_change_role,
   has_column_privilege('axiora_auth','axiora.users','role','INSERT') auth_insert_role,
   has_column_privilege('axiora_auth','axiora.users','uid','INSERT') auth_registration,
   (SELECT condeferrable FROM pg_constraint WHERE conrelid='axiora.insurance_user_links'::regclass AND conname='insurance_user_links_replaced_by_fkey') replacement_fk_deferrable`)).rows[0];
 const constraints=(await c.query(`SELECT conrelid::regclass::text AS relation,conname,pg_get_constraintdef(oid) definition FROM pg_constraint WHERE conrelid IN
   ('axiora.users'::regclass,'axiora.constats'::regclass,'axiora.insurance_user_links'::regclass,'axiora.constat_parties'::regclass) AND contype IN ('p','f') ORDER BY conrelid::regclass::text,conname`)).rows;
 const owners=(await c.query(`SELECT relname,pg_get_userbyid(relowner) owner FROM pg_class WHERE oid IN ('axiora.users'::regclass,'axiora.constats'::regclass,'axiora.insurance_user_links'::regclass,'axiora.constat_parties'::regclass,'axiora.schema_migrations'::regclass) ORDER BY relname`)).rows;
 await c.query('COMMIT');
 const file='MANUAL-55440-READONLY-'+randomUUID()+'.json';
 const result={mode:'READ ONLY',sqlWrites:0,identity:{database:id.db,port:id.port,directory:id.directory,systemIdentifier:id.id,version:id.version},history,originalHashesMatch:hashesMatch,icu,counts,normalizationDifferences,structure,missingColumns,compatibility,constraints,owners,privateAccountAndContractValuesOmitted:true};
 await writeFile(resolve(root,file),JSON.stringify(result,null,2),{flag:'wx'});
 console.log(JSON.stringify({artifact:file,...result}));
}catch(e){console.error('READONLY inspection BLOCKED; '+(e.code??e.name)+'; no private diagnostics');process.exitCode=1;}
finally{if(c){await c.query('ROLLBACK').catch(()=>{});c.release();}await pool?.end();}
