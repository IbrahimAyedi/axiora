param([string]$DeviceId='', [string]$AvdName='', [switch]$SkipMobile, [switch]$CheckOnly,
    [string]$ImportPath='', [string]$ExportManifest='')
. (Join-Path $PSScriptRoot 'pfa_qa.ps1')
$lock=$null
try {
    foreach($path in @('firebase.qa.json','tool/start_qa_emulators.ps1',
        'tool/pfa_accounts_check.cjs','.env',
        'document_ai/app.py','document_ai/.venv/Scripts/python.exe','document_ai/.env',
        'damage_ai/app.py','damage_ai/.env','damage_ai/.venv/Scripts/python.exe','damage_ai/models/damage_best.pt','damage_ai/models/panel_best.pt',
        'axiora-admin-main/axiora-admin-frontend/node_modules/@angular/cli/bin/ng.js')) {
        $null=Require-File (Join-Path $script:PfaRoot $path)
    }
    foreach($cmd in @('firebase.cmd','node.exe','npm.cmd','powershell.exe')) {$null=Find-Executable $cmd}
    $java=Require-File 'C:/Program Files/Java/jdk-21.0.12/bin/java.exe'
    $version=(& $java --version | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $version -notmatch '(?m)^(?:java|openjdk) 21[.]') {throw 'Required JDK 21 verification failed.'}
    Write-Host ($version.Split([Environment]::NewLine)[0])
    if (-not $SkipMobile) {$null=Find-Executable 'flutter.bat' 'C:/flutter/bin/flutter.bat';$null=Get-PfaAdb}
    $config=Get-Content -LiteralPath (Join-Path $script:PfaMobile 'firebase.qa.json') -Raw | ConvertFrom-Json
    foreach($pair in @(@('auth',9099),@('firestore',8085),@('functions',5001),@('storage',9199))) {
        if($config.emulators.($pair[0]).host -ne '127.0.0.1' -or $config.emulators.($pair[0]).port -ne $pair[1]) {throw 'Unexpected QA emulator host/port configuration.'}
    }
    if ($config.firestore.rules -ne 'firestore.demo.rules' -or $config.storage.rules -ne 'storage.rules') {throw 'Unexpected QA rule sources.'}
    $selection=Resolve-PfaRestoreSelection $ImportPath $ExportManifest
    $ImportPath=$selection.ImportPath;$ExportManifest=$selection.ExportManifest
    # No startup operation ever stops, clears, seeds or exports. Reused processes
    # are not adopted into STOP ownership. Only newly created workers are tracked.
    if (-not $CheckOnly) {
        New-Item -ItemType Directory -Path $script:PfaLogs -Force | Out-Null
        $lock=[IO.File]::Open((Join-Path $script:PfaLogs 'launcher.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    }
    $state=[pscustomobject]@{version=2;root=$script:PfaRoot;project='demo-axiora-01';runId=[guid]::NewGuid().ToString('N');services=@();createdUtc=[DateTime]::UtcNow.ToString('o')}
    $script:PfaCancellation=Join-Path $script:PfaLogs "$($state.runId).stop"
    $hubReachable=$false
    try {$hubReachable=Test-LocalTcpPort -Port 4400} catch {}
    if ((Get-Listener 4400) -or $hubReachable) {
        Assert-PfaFirebaseRouting
        Wait-QAEmulators -TimeoutSeconds 15
        Write-Host 'REUSED Firebase QA. No import, reset or export performed.'
        if ($ImportPath) {Write-Host 'Export verified but NOT imported: active QA always takes precedence.'}
    } else {
        Assert-PfaFirebaseStopped
        if ($CheckOnly) {throw 'Firebase QA is stopped; CheckOnly starts nothing.'}
        if (-not $ImportPath) {throw 'Cold QA startup requires -ImportPath and -ExportManifest; empty QA startup is forbidden.'}
        $null=Assert-PfaExport $ImportPath $ExportManifest -RequireOriginalAccounts
        Start-PfaWorker $state 'firebase' @(9099,8085,5001,9199,4400,4500,9150,9299,9499) $script:PfaMobile '' '' $ImportPath $ExportManifest
        Wait-QAEmulators -TimeoutSeconds 300 -StopFile $script:PfaCancellation
        Assert-PfaFirebaseRouting
    }
    Assert-PfaTriggers
    Ensure-PfaService $state 'ocr' 5050 'http://127.0.0.1:5050/api/documents/health' 'ocr' (Join-Path $script:PfaRoot 'document_ai') -CheckOnly:$CheckOnly
    Ensure-PfaService $state 'damage' 5051 'http://127.0.0.1:5051/health' 'damage' (Join-Path $script:PfaRoot 'damage_ai') -CheckOnly:$CheckOnly
    Ensure-PfaService $state 'admin' 4202 'http://127.0.0.1:4202/' '' (Join-Path $script:PfaRoot 'axiora-admin-main/axiora-admin-frontend') -CheckOnly:$CheckOnly
    $flutterStatus='SKIPPED'
    if (-not $SkipMobile) {
        if (Test-PfaRunningAndroid $DeviceId) {$flutterStatus='REUSED'}
        elseif ($CheckOnly) {throw 'Flutter Android is not running; CheckOnly starts nothing.'}
        else {
            Start-PfaWorker $state 'flutter' @() $script:PfaMobile $DeviceId $AvdName
            $deadline=[DateTime]::UtcNow.AddSeconds(600)
            $marker=Join-Path $script:PfaLogs "$($state.runId)-android.json"
            do {
                if(Test-Path -LiteralPath $script:PfaCancellation){throw 'Startup cancelled.'}
                if(Test-Path -LiteralPath $marker){$flutterStatus='RUNNING';break}
                if(Test-Path -LiteralPath (Join-Path $script:PfaLogs "$($state.runId)-flutter.failed")){throw 'Android startup failed; inspect logs/pfa/flutter.log.'}
                Start-Sleep -Seconds 2
            }while([DateTime]::UtcNow -lt $deadline)
            if($flutterStatus -ne 'RUNNING'){throw 'Android startup timed out; inspect logs/pfa/flutter.log.'}
        }
    }
    $node=Find-Executable 'node.exe'
    $raw=& $node (Join-Path $PSScriptRoot 'pfa_accounts_check.cjs')
    if ($LASTEXITCODE -ne 0) {throw 'Read-only QA account check failed. No account modified.'}
    $accounts=$raw | ConvertFrom-Json
    Write-Host 'QA services READY: Firebase 9099/8085/5001/9199; Document AI 5050; Damage AI 5051; Admin 4202.'
    Write-Host "Flutter Android: $flutterStatus | Automatic provisioning: DISABLED."
    foreach($account in $accounts.checks) {Write-Host "$($account.email): exists=$($account.exists), enabled=$($account.enabled), verified=$($account.emailVerified), role=$($account.profileRoleMatches)"}
    if (-not $accounts.ready) {throw 'LOGIN NOT READY: original QA identities/profiles missing or unusable. Existing data preserved. Supply a verified export containing them for an explicitly approved future restart; no automatic repair.'}
    Write-Host 'AXIORA QA READY; original demo identities and profiles verified (password sign-in not attempted).'
    $global:LASTEXITCODE=0
} catch {
    Write-Host "QA STARTUP BLOCKED: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'Existing services/data left intact. Do not run the legacy seeder or stop healthy services.'
    exit 1
} finally {if($lock){$lock.Dispose()}}
