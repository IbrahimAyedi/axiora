# Focused regressions; no live service operations, production, seeding or imports.
. (Join-Path $PSScriptRoot 'pfa_qa.ps1')
$checks=0
function Assert-Test([bool]$Condition,[string]$Message) {
    if (-not $Condition) {throw $Message}
    $script:checks++
}
function Expect-Blocked([scriptblock]$Action,[string]$Pattern) {
    $blocked=$false
    try {& $Action | Out-Null} catch {$blocked=$_.Exception.Message -match $Pattern}
    Assert-Test $blocked "Expected blocker: $Pattern"
}
# Inspect executable commands, not just comments or filename guesses.
foreach($file in @('pfa_run.ps1','pfa_worker.ps1','start_qa_emulators.ps1')) {
    $tokens=$null;$errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $file),[ref]$tokens,[ref]$errors)
    Assert-Test (@($errors).Count -eq 0) "$file must parse"
    $commands=@($ast.FindAll({param($node) $node -is [Management.Automation.Language.CommandAst]},$true))
    Assert-Test (-not @($commands | Where-Object { $_.Extent.Text -match 'pfa_seed[.]cjs|provision_initial_accounts|Stop-PfaRun|Clear-PfaStalePorts|Stop-Process|Stop-PfaTree|emulators:export' }).Count) "$file must not provision, stop, reset or export"
}
Expect-Blocked {Assert-PfaExport '' ''} 'Cold QA startup requires'
# Private test fixtures under build; no real export is changed or imported.
$fixture=Join-Path $script:PfaMobile ('build/pfa/qa-safety-'+[guid]::NewGuid().ToString('N'))
$export=Join-Path $fixture 'export'
foreach($name in @('auth_export','firestore_export','storage_export')) {New-Item -ItemType Directory -Path (Join-Path $export $name) -Force | Out-Null}
$meta=@{auth=@{path='auth_export'};firestore=@{path='firestore_export'};storage=@{path='storage_export'}}
$meta | ConvertTo-Json | Set-Content (Join-Path $export 'firebase-export-metadata.json') -Encoding UTF8
@{users=@(@{email='qa-admin@axiora.test'},@{email='qa-driver@axiora.test'})} | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $export 'auth_export/accounts.json') -Encoding UTF8
'fixture' | Set-Content (Join-Path $export 'firestore_export/fixture')
'fixture' | Set-Content (Join-Path $export 'storage_export/fixture')
$files=@{}
foreach($file in Get-ChildItem -LiteralPath $export -Recurse -File) {$files[$file.FullName.Substring($export.Length+1)]=(Get-FileHash $file.FullName -Algorithm SHA256).Hash}
$proof=@{project='demo-axiora-01';status='VERIFIED';files=$files}
$manifest=Join-Path $fixture 'manifest.json'
$proof | ConvertTo-Json -Depth 5 | Set-Content $manifest -Encoding UTF8
Assert-Test ((Assert-PfaExport $export $manifest -RequireOriginalAccounts) -eq $export) 'Complete verified export accepted'
$pinPath=Join-Path $fixture 'restore-selection.json'
$pin=@{project='demo-axiora-01';status='VERIFIED';
    importPath=$export.Substring($script:PfaRoot.Length+1);
    exportManifest=$manifest.Substring($script:PfaRoot.Length+1);
    manifestSha256=(Get-FileHash $manifest -Algorithm SHA256).Hash}
$pin | ConvertTo-Json | Set-Content $pinPath -Encoding UTF8
$selection=Resolve-PfaRestoreSelection '' '' $pinPath
Assert-Test ($selection.ImportPath -eq $export -and $selection.ExportManifest -eq $manifest) 'Default restore uses pinned verified export'
$selection=Resolve-PfaRestoreSelection $export $manifest $pinPath
Assert-Test ($selection.ImportPath -eq $export) 'Explicit matching checkpoint accepted without import'
Expect-Blocked {Resolve-PfaRestoreSelection $fixture $manifest $pinPath} 'Outdated/unselected'
Expect-Blocked {Resolve-PfaRestoreSelection $export '' $pinPath} 'Specify both'
$pin.manifestSha256=('0'*64);$pin | ConvertTo-Json | Set-Content $pinPath -Encoding UTF8
Expect-Blocked {Resolve-PfaRestoreSelection '' '' $pinPath} 'manifest hash mismatch'
$proof.project='axiora-01';$proof | ConvertTo-Json -Depth 5 | Set-Content $manifest -Encoding UTF8
Expect-Blocked {Assert-PfaExport $export $manifest} 'demo-axiora-01'
$proof.project='demo-axiora-01';$proof | ConvertTo-Json -Depth 5 | Set-Content $manifest -Encoding UTF8
'tampered' | Set-Content (Join-Path $export 'storage_export/fixture')
Expect-Blocked {Assert-PfaExport $export $manifest} 'SHA256 mismatch'
'fixture' | Set-Content (Join-Path $export 'storage_export/fixture')
$saved=$files['storage_export\fixture'];$files.Remove('storage_export\fixture');$files['..\outside']=$saved
$proof | ConvertTo-Json -Depth 5 | Set-Content $manifest -Encoding UTF8
Expect-Blocked {Assert-PfaExport $export $manifest} 'Unsafe or duplicate'
$files.Remove('..\outside');$files['storage_export\fixture']=$saved
# A hash-valid export that lacks the original identities is still not restorable.
@{users=@(@{email='synthetic@example.test'})} | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $export 'auth_export/accounts.json') -Encoding UTF8
$files['auth_export\accounts.json']=(Get-FileHash (Join-Path $export 'auth_export/accounts.json') -Algorithm SHA256).Hash
$proof | ConvertTo-Json -Depth 5 | Set-Content $manifest -Encoding UTF8
Expect-Blocked {Assert-PfaExport $export $manifest -RequireOriginalAccounts} 'lacks original QA account'
# Simulate service states. Never call a real Start/Stop implementation.
$script:listener=$true;$script:healthy=$true;$script:routeSafe=$true;$script:starts=0
function Get-Listener {if($script:listener){[pscustomobject]@{OwningProcess=123}}}
function Test-LocalTcpPort {return $script:listener}
function Assert-PfaServiceRouting {if(-not $script:routeSafe){throw 'QA mismatch'}}
function Test-ServiceHealth {return $script:healthy}
function Start-PfaWorker {$script:starts++}
function Wait-PfaHealth {}
Ensure-PfaService $null 'ocr' 5050 'http://127.0.0.1:5050/api/documents/health' 'ocr' '.'
Assert-Test ($script:starts -eq 0) 'Healthy service must be reused'
$script:healthy=$false
Expect-Blocked {Ensure-PfaService $null 'ocr' 5050 'unused' 'ocr' '.'} 'unhealthy'
Assert-Test ($script:starts -eq 0) 'Unhealthy service must not be restarted'
$script:healthy=$true;$script:routeSafe=$false
Expect-Blocked {Ensure-PfaService $null 'ocr' 5050 'unused' 'ocr' '.'} 'QA mismatch'
Assert-Test ($script:starts -eq 0) 'Wrong environment must not be restarted'
$script:listener=$false;$script:routeSafe=$true
Expect-Blocked {Ensure-PfaService $null 'ocr' 5050 'unused' 'ocr' '.' -CheckOnly} 'CheckOnly'
Assert-Test ($script:starts -eq 0) 'CheckOnly must never start a service'
Ensure-PfaService $null 'ocr' 5050 'unused' 'ocr' '.'
Assert-Test ($script:starts -eq 1) 'Missing service starts exactly once'
$script:listener=$true
Expect-Blocked {Assert-PfaFirebaseStopped} 'occupied'
$script:listener=$false
Assert-PfaFirebaseStopped
Assert-Test ($script:starts -eq 1) 'No implicit Firebase restart/import'
"QA launcher regressions: $checks PASS; fixture retained at $fixture"
