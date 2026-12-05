import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, symlink, unlink, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
const script = fileURLToPath(new URL('start-existing-cluster.ps1', import.meta.url));
const helper = fileURLToPath(new URL('start-only-safety.ps1', import.meta.url));
const quote = value => "'" + value.replaceAll("'", "''") + "'";
function ps(code) {
 return spawnSync('powershell.exe', ['-NoProfile','-NonInteractive','-EncodedCommand',Buffer.from(code,'utf16le').toString('base64')], {encoding:'utf8',windowsHide:true,timeout:15000});
}
function refused(code) {
 const result=ps(`$ErrorActionPreference='Stop'; . ${quote(helper)}; try { ${code}; exit 42 } catch { exit 0 }`);
 assert.equal(result.status,0,result.stderr);
}
test('Windows PowerShell 5.1 parses startup and pure preflight helpers', () => {
 const result=ps(`$ErrorActionPreference='Stop'; if ($PSVersionTable.PSVersion.Major -ne 5) {exit 2}; foreach ($path in @(${quote(script)},${quote(helper)})) { $t=$null;$e=$null;[void][System.Management.Automation.Language.Parser]::ParseFile($path,[ref]$t,[ref]$e);if ($e.Count) {exit 3}}`);
 assert.equal(result.status,0,result.stderr);
});
test('default, false execute and invalid options cannot reach startup', () => {
 for (const args of [[],['-Execute:$false'],['-Execute','-UnknownOption'],['-Execute','unexpected']]) {
  const result=spawnSync('powershell.exe',['-NoProfile','-NonInteractive','-File',script,...args],{encoding:'utf8',windowsHide:true,timeout:15000});
  assert.notEqual(result.status,0);
  assert.doesNotMatch(result.stdout,/Verifying system_identifier|Starting PostgreSQL cluster|READY/);
 }
});
test('physical preflight rejects junction, redirected ancestor, mismatched and missing paths', async () => {
 const root=await mkdtemp(join(tmpdir(),'axiora-start-unit-'));
 const physical=join(root,'physical'); const redirect=join(root,'redirect');
 await mkdir(join(physical,'cluster'),{recursive:true});
 try {
  await symlink(physical,redirect,'junction');
  refused(`Assert-ClusterTree ${quote(root)}`);
  refused(`Assert-PhysicalPath ${quote(redirect)} ${quote(redirect)}`);
  refused(`Assert-PhysicalPath ${quote(join(redirect,'cluster'))} ${quote(join(redirect,'cluster'))}`);
  refused(`Assert-PhysicalPath ${quote(physical)} ${quote(join(root,'other'))}`);
  refused(`Assert-PhysicalPath ${quote(join(root,'absent'))} ${quote(join(root,'absent'))}`);
  refused("Assert-PhysicalPath 'relative/path' 'relative/path'");
  const valid=ps(`$ErrorActionPreference='Stop'; . ${quote(helper)}; Assert-PhysicalPath ${quote(physical)} ${quote(physical)}`);
  assert.equal(valid.status,0,valid.stderr);
 } finally {
  // Unlink the test junction itself before deleting our uniquely allocated temp tree.
  await unlink(redirect).catch(()=>{}); await rm(root,{recursive:true,force:true});
 }
});
test('physical system identifier is mandatory and exact', () => {
 for (const [physical,expected] of [['1234567890123456789','1234567890123456780'],['','1234567890123456789'],['not-a-number','not-a-number']]) {
  refused(`Assert-SystemIdentifier ${quote(physical)} ${quote(expected)}`);
 }
 const result=ps(`$ErrorActionPreference='Stop'; . ${quote(helper)}; Assert-SystemIdentifier '1234567890123456789' '1234567890123456789'`);
 assert.equal(result.status,0,result.stderr);
});

test('SQL identity rejects each wrong field and never accepts a listening port as identity', async () => {
 const root=await mkdtemp(join(tmpdir(),'axiora-sql-identity-unit-'));
 try {
  const fields=['axiora_constats_it','axiora_it_operator','127.0.0.1','55439','170011','origin',root,'1234567890123456789','a'.repeat(64)];
  const context=`$m=@{systemIdentifier='1234567890123456789';marker='${'a'.repeat(64)}'};$t=@{host='127.0.0.1';port=55439;database='axiora_constats_it'};`;
  for(let index=0;index<fields.length;index++){
   const wrong=[...fields];wrong[index]=index===3?'5432':index===4?'160011':'wrong';
   refused(`${context} Assert-SqlIdentity -Fields @(${wrong.map(quote).join(',')}) -Manifest $m -Target $t -ClusterPath ${quote(root)}`);
  }
  const valid=ps(`$ErrorActionPreference='Stop';. ${quote(helper)};${context} Assert-SqlIdentity -Fields @(${fields.map(quote).join(',')}) -Manifest $m -Target $t -ClusterPath ${quote(root)}`);
  assert.equal(valid.status,0,valid.stderr);
 } finally {await rm(root,{recursive:true,force:true});}
});
