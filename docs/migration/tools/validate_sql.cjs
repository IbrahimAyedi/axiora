// Offline only. Usage: node validate_sql.cjs ABSOLUTE_PATH_TO_libpg-query [prepared-driver.psql]
// Parser dependency: @libpg-query/parser@17.8.0 installed outside application dependencies.
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const assert = require('assert/strict');
const root = path.resolve(__dirname, '..');
const sqlDir = path.join(root, 'sql');
const pg = require(path.resolve(process.argv[2]));
const names = a => (a || []).map(x => x.String.sval);
const tables = new Map(), indexes = new Map(), fks = [], triggers = [], functions = new Set(), views = new Set();
const report = {mode:'OFFLINE_ONLY_NO_DATABASE_CONNECTION', parserPackage:'@libpg-query/parser@17.8.0', files:[], limitations:[
 'SQL and PL/pgSQL parsing does not replace server compilation and catalog/type resolution.',
 'Catalog resolution, ACL inheritance, constraint execution and concurrency were not tested on a server.',
 'psql meta-command execution and the interactive password prompt were not exercised.'
]};
function constraint(table, c, col) {
 const t = tables.get(table);
 if (c.contype === 'CONSTR_PRIMARY' || c.contype === 'CONSTR_UNIQUE') {
  const cols = c.keys ? names(c.keys) : [col];
  t.keys.push(cols); if (c.contype === 'CONSTR_PRIMARY') t.pk = cols;
 }
 if (c.contype === 'CONSTR_FOREIGN') fks.push({table, cols: c.fk_attrs ? names(c.fk_attrs) : [col], target:c.pktable.relname, refs:names(c.pk_attrs)});
}
function inspect(stmt) {
 const kind = Object.keys(stmt)[0], s = stmt[kind];
 assert(!['DropStmt','TruncateStmt','DeleteStmt','CreateExtensionStmt','CreatedbStmt','CreateRoleStmt','AlterRoleStmt','AlterDatabaseStmt'].includes(kind),`Forbidden SQL ${kind}`);
 if (kind === 'CreateStmt') {
  const name = s.relation.relname;
  assert(!tables.has(name),`Duplicate table ${name}`);
  const t = {cols:new Map(),keys:[],pk:[]}; tables.set(name,t);
  for (const e of s.tableElts || []) if (e.ColumnDef) {
   const c = e.ColumnDef; assert(!t.cols.has(c.colname)); t.cols.set(c.colname,names(c.typeName.names).join('.'));
  }
  for (const e of s.tableElts || []) {
   if (e.ColumnDef) for (const c of e.ColumnDef.constraints || []) constraint(name,c.Constraint,e.ColumnDef.colname);
   if (e.Constraint) constraint(name,e.Constraint);
  }
 } else if (kind === 'AlterTableStmt') {
  assert(tables.has(s.relation.relname));
  for (const cmd of s.cmds || []) if (cmd.AlterTableCmd.def?.Constraint) constraint(s.relation.relname,cmd.AlterTableCmd.def.Constraint);
 } else if (kind === 'IndexStmt') {
  const t = tables.get(s.relation.relname); assert(t,`Index target missing ${s.relation.relname}`);
  const cols = s.indexParams.map(x => x.IndexElem.name);
  for (const col of cols) assert(t.cols.has(col),`Index column missing ${s.relation.relname}.${col}`);
  assert(!indexes.has(s.idxname),`Duplicate index ${s.idxname}`); indexes.set(s.idxname,{table:s.relation.relname,cols});
  if (!s.whereClause) t.keys.push(cols);
 } else if (kind === 'CreateFunctionStmt') functions.add(names(s.funcname).join('.'));
 else if (kind === 'CreateTrigStmt') triggers.push(s);
 else if (kind === 'ViewStmt') views.add(s.view.relname);
}
async function run() {
 const manifest = JSON.parse(fs.readFileSync(path.join(sqlDir,'manifest.json'),'utf8'));
 assert.deepEqual(manifest.map(x=>x.version),[1,2,3,4,5,6,7]);
 for (const f of fs.readdirSync(sqlDir).filter(x=>x.endsWith('.sql')).sort()) {
  const buf = fs.readFileSync(path.join(sqlDir,f));
  const entry = manifest.find(x=>x.filename===f);
  if (entry) assert.equal(crypto.createHash('sha256').update(buf).digest('hex'),entry.sha256,`Checksum ${f}`);
  const sql = buf.toString('utf8').split(/\r?\n/).filter(x=>!x.trimStart().startsWith('\\')).join('\n');
  const ast = await pg.parse(sql);
  const pl = await pg.parsePlPgSQL(sql);
  assert(ast.version >= 170000 && ast.version < 180000, 'Expected PG17 grammar'); report.grammarVersion = ast.version;
  report.files.push({file:f,statements:ast.stmts.length,syntax:'PASS',plpgsqlBodies:pl.plpgsql_funcs?.length || 0});
  if (entry) for (const x of ast.stmts) inspect(x.stmt);
 }
 for (const [name,t] of tables) assert(t.pk.length,`Missing primary key ${name}`);
 // Check referenced key uniqueness using real PK/UNIQUE only, not arbitrary indexes.
 // t.keys includes indexes for FK coverage, so collect uniqueness from constraints independently.
 const unique = new Map([...tables].map(([k])=>[k,[]]));
 for (const e of manifest) {
  const ast = await pg.parse(fs.readFileSync(path.join(sqlDir,e.filename),'utf8'));
  for (const {stmt} of ast.stmts) if (stmt.CreateStmt) {
   const s = stmt.CreateStmt;
   for (const e of s.tableElts || []) {
    const cs = e.Constraint ? [[e.Constraint,null]] : (e.ColumnDef?.constraints || []).map(x=>[x.Constraint,e.ColumnDef.colname]);
    for (const [c,col] of cs) if (['CONSTR_PRIMARY','CONSTR_UNIQUE'].includes(c.contype)) unique.get(s.relation.relname).push(c.keys ? names(c.keys):[col]);
   }
  }
 }
 for (const fk of fks) {
  const from = tables.get(fk.table), to = tables.get(fk.target); assert(to,`Missing FK table ${fk.target}`);
  const refs = fk.refs.length ? fk.refs : to.pk;
  assert.equal(fk.cols.length,refs.length,`FK arity ${fk.table}`);
  assert(unique.get(fk.target).some(x=>JSON.stringify(x)===JSON.stringify(refs)),`FK target is not unique ${fk.target}(${refs})`);
  fk.cols.forEach((c,i)=>assert.equal(from.cols.get(c),to.cols.get(refs[i]),`FK type/column ${fk.table}.${c}`));
  assert(from.keys.some(x=>fk.cols.every((c,i)=>x[i]===c)),`Missing FK index prefix ${fk.table}(${fk.cols})`);
 }
 for (const t of triggers) {
  assert(tables.has(t.relation.relname),`Missing trigger table ${t.relation.relname}`);
  assert(functions.has(names(t.funcname).join('.')),`Missing trigger function ${names(t.funcname)}`);
 }
 if (process.argv[3]) {
  const driver = fs.readFileSync(process.argv[3],'utf8').split(/\r?\n/).filter(x=>!x.trimStart().startsWith('\\')).map(x=>x.replace(/\s*\\gset\s*$/,';')).join('\n');
  const ast = await pg.parse(driver); report.preparedDriverStatements = ast.stmts.length;
  const pl = await pg.parsePlPgSQL(driver); report.preparedDriverPlpgsqlBodies = pl.plpgsql_funcs?.length || 0;
 }
 report.tables = [...tables.keys()]; report.tableCount = tables.size; report.foreignKeys = fks.length;
 report.indexes = indexes.size; report.triggers = triggers.length; report.functions = functions.size; report.views = [...views];
 report.result = 'PASS_STATIC_CHECKS_ONLY';
 fs.writeFileSync(path.join(root,'VALIDATION_V007.json'),JSON.stringify(report,null,2)+'\n');
 console.log(JSON.stringify(report,null,2));
}
run().catch(e=>{console.error(e.stack);process.exitCode=1});
