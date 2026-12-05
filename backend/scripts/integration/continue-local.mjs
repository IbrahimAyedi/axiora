// Continue only the documented test-expectation failure; never provision/reset.
import assert from 'node:assert/strict';
import { readFile, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { sandbox, approval } from './safety.mjs';
assert.equal(process.argv[2],'--authorized-task-5c2b');
const env={...process.env};
for(const k of Object.keys(env)) if(/^PG/i.test(k)||k==='DATABASE_URL'||k==='AXIORA_IT_SOURCE_OWNER_PASSWORD')delete env[k];
const decrypted=spawnSync('powershell.exe',['-NoProfile','-NonInteractive','-Command',
  '$s=ConvertTo-SecureString ([Console]::In.ReadToEnd().Trim()); [System.Net.NetworkCredential]::new("",$s).Password'],
  {input:await readFile(resolve(sandbox,'credentials.dpapi'),'utf8'),encoding:'utf8',windowsHide:true,env});
assert.equal(decrypted.status,0);
const credentials=JSON.parse(decrypted.stdout);
await writeFile(resolve(sandbox,'integration-initial-results.txt'),await readFile(resolve(sandbox,'integration-results.txt')),{flag:'wx'});
const r=spawnSync(process.execPath,['scripts/integration/run.mjs','--execute-isolated'],{cwd:resolve(sandbox,'../../backend'),
  env:{...env,AXIORA_IT_APPROVAL:approval,AXIORA_IT_CONTINUE:'AFTER_LATITUDE_TEST_EXPECTATION_FIX',
    AXIORA_IT_OPERATOR_PASSWORD:credentials.operator,AXIORA_IT_APP_PASSWORD:credentials.app,AXIORA_IT_AUTH_PASSWORD:credentials.auth},
  encoding:'utf8',windowsHide:true,timeout:120000,maxBuffer:1024*1024});
await writeFile(resolve(sandbox,'integration-continuation-results.txt'),r.stdout+r.stderr,{flag:'wx'});
process.stdout.write(r.stdout);process.stderr.write(r.stderr);process.exitCode=r.status===0?0:1;
