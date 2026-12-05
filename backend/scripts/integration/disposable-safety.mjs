import assert from 'node:assert/strict';
import { readFile, lstat } from 'node:fs/promises';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { Pool } from 'pg';

export const root = fileURLToPath(new URL('../../../', import.meta.url));
export const home = resolve(root, '.local/disposable');
export const cluster = resolve(home, 'cluster');
export const target = Object.freeze({host:'127.0.0.1', port:55441, database:'axiora_disposable_it'});
export const bin = 'C:/Program Files/PostgreSQL/17/bin';
export let lastSqlFailure;
export function childEnv() {
  return Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^PG/i.test(k) && k !== 'DATABASE_URL'));
}
export function native(name, args, input) {
  const result = spawnSync(resolve(bin,name+'.exe'),args,{input,encoding:'utf8',windowsHide:true,env:childEnv(),timeout:60000});
  assert.equal(result.status,0,`${name} failed; private diagnostics suppressed`);
  return result.stdout;
}
export function powershell(code, input) {
  const r=spawnSync('powershell.exe',['-NoProfile','-NonInteractive','-EncodedCommand',Buffer.from("$ErrorActionPreference='Stop';"+code,'utf16le').toString('base64')],
    {input,encoding:'utf8',windowsHide:true,env:childEnv(),timeout:15000});
  assert.equal(r.status,0,'Windows safety/DPAPI operation failed; private diagnostics suppressed');return r.stdout.trim();
}
export async function physical(path) {
  const absolute=resolve(path);
  let part=absolute;
  while(true) {
    const info=await lstat(part);
    assert(!info.isSymbolicLink(),'Redirected filesystem path');
    if(dirname(part)===part)break;part=dirname(part);
  }
  // .NET also checks NTFS reparse points that Node does not expose as symlinks.
  // Keep this command self-contained for non-interactive PowerShell on Windows.
  const escaped=absolute.replaceAll("'", "''");
  powershell(`$item=Get-Item -LiteralPath '${escaped}' -Force;
    while($null -ne $item){
      if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Redirected filesystem component'}
      if($item -is [IO.FileInfo]){$item=$item.Directory}else{$item=$item.Parent}
    }`);
  return absolute;
}
export function control(directory) {
  const output=native('pg_controldata',[directory]);
  const id=output.match(/Database system identifier:\s+(\d+)/)?.[1];
  assert.match(id??'',/^\d{15,25}$/);return id;
}
export async function load() {
  await physical(cluster);
  const m=JSON.parse(await readFile(resolve(home,'manifest.json'),'utf8'));
  assert.equal(m.format,1);assert.equal(m.disposable,true);
  assert.deepEqual(m.target,target);assert.equal(resolve(m.dataDirectory),cluster);
  assert.equal(control(cluster),m.systemIdentifier);
  assert.equal((await readFile(resolve(cluster,'AXIORA_IT_MARKER'),'utf8')).trim(),m.marker);
  assert.match(m.marker,/^[a-f0-9]{64}$/);
  assert.deepEqual(m.protected.map(p=>p.port),[5432,55439,55440]);
  const protectedPaths=['C:/Program Files/PostgreSQL/17/data',resolve(root,'.local/constats-it/cluster'),resolve(root,'.local/flutter-e2e/cluster')];
  for(const [i,p] of m.protected.entries()) {
    assert.equal(resolve(p.dataDirectory),resolve(protectedPaths[i]));
    assert.equal(control(p.dataDirectory),p.systemIdentifier);
  }
  assert.equal(new Set(m.protected.map(p=>p.systemIdentifier)).size,3);
  assert(m.protected.every(p=>p.systemIdentifier!==m.systemIdentifier && resolve(p.dataDirectory)!==cluster));
  return m;
}
export async function secrets() {
  await physical(resolve(home,'credentials.dpapi'));
  // ConvertFrom-SecureString without a key stores a hex-encoded CurrentUser DPAPI blob.
  // Use the Windows API directly; the non-interactive shell may block module autoload.
  return JSON.parse(powershell(`
    $null=[Reflection.Assembly]::Load('System.Security, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a')
    $encoded=[Console]::In.ReadToEnd().Trim()
    if($encoded -cnotmatch '^(?:[0-9a-f]{2})+$'){throw 'Invalid DPAPI blob'}
    $blob=[byte[]]::new($encoded.Length / 2)
    for($i=0;$i -lt $blob.Length;$i++){$blob[$i]=[Convert]::ToByte($encoded.Substring(2*$i,2),16)}
    $plain=[Security.Cryptography.ProtectedData]::Unprotect($blob,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
    try{[Console]::OutputEncoding=[Text.Encoding]::UTF8; [Console]::Write([Text.Encoding]::Unicode.GetString($plain))}
    finally{[Array]::Clear($plain,0,$plain.Length)}
  `,await readFile(resolve(home,'credentials.dpapi'),'utf8')));
}
export function rawPool(user,password,database=target.database) {
  return new Pool({...target,database,user,password,max:8,ssl:false,options:'-c search_path=pg_catalog,public',connectionTimeoutMillis:3000,
    statement_timeout:10000,idle_in_transaction_session_timeout:15000,application_name:'axiora-disposable-validation'});
}
export async function identity(client,user,m,operator=false) {
  const {rows:[r]}=await client.query(`SELECT current_database() db,current_user AS role,host(inet_server_addr()) host,
    inet_server_port() port,current_setting('server_version_num')::int version,current_setting('session_replication_role') replication`);
  assert.deepEqual({db:r.db,role:r.role,host:r.host,port:r.port},{db:target.database,role:user,host:target.host,port:target.port});
  assert(r.version>=170000&&r.version<180000);assert.equal(r.replication,'origin');
  assert.deepEqual((await client.query('SELECT marker FROM axiora_it.identity')).rows,[{marker:m.marker}]);
  if(operator) {
    const {rows:[p]}=await client.query("SELECT current_setting('data_directory') directory,system_identifier::text id FROM pg_control_system()");
    assert.equal(resolve(p.directory),cluster);assert.equal(p.id,m.systemIdentifier);
  }
}
// Same pinned connection for identity and statement. An aborted transaction can only rollback.
export function guarded(pool,user,m,operator) {
  return {async connect() {
    await physical(cluster);assert.equal(control(cluster),m.systemIdentifier);
    const c=await pool.connect();let failed=false;
    try {await identity(c,user,m,user==='axiora_disposable_operator');}catch(e){c.release(true);throw e;}
    return {release:e=>c.release(e),async query(sql,values) {
      if(operator)await identity(operator,'axiora_disposable_operator',m,true);
      if(failed) {assert.equal(sql.trim().toUpperCase(),'ROLLBACK');const r=await c.query(sql,values);failed=false;await identity(c,user,m);return r;}
      await identity(c,user,m,user==='axiora_disposable_operator');
      try{return await c.query(sql,values);}catch(e){failed=true;lastSqlFailure={code:e.code,constraint:e.constraint,routine:e.routine,message:e.message};throw e;}
    }};
  },async query(sql,values){const c=await this.connect();try{return await c.query(sql,values);}finally{c.release();}}};
}
