# QA-only preconditions shared by the launcher and the direct emulator helper.
. (Join-Path $PSScriptRoot 'pfa_common.ps1')

function Resolve-PfaRestoreSelection([string]$ImportPath, [string]$ExportManifest,
    [string]$ConfigurationPath=(Join-Path $script:PfaRoot '.axiora-qa-restore.json')) {
    if ([bool]$ImportPath -ne [bool]$ExportManifest) {throw 'Specify both -ImportPath and -ExportManifest.'}
    if (Test-Path -LiteralPath $ConfigurationPath) {
        $pin=Get-Content -LiteralPath $ConfigurationPath -Raw | ConvertFrom-Json
        if ($pin.project -ne 'demo-axiora-01' -or $pin.status -ne 'VERIFIED') {throw 'Invalid QA restore configuration.'}
        $pinnedRoot=(Resolve-Path -LiteralPath (Join-Path $script:PfaRoot $pin.importPath)).Path
        $pinnedManifest=(Resolve-Path -LiteralPath (Join-Path $script:PfaRoot $pin.exportManifest)).Path
        if ((Get-FileHash -LiteralPath $pinnedManifest -Algorithm SHA256).Hash -ne $pin.manifestSha256) {throw 'Pinned QA manifest hash mismatch.'}
        if ($ImportPath -and ((Resolve-Path -LiteralPath $ImportPath).Path -ne $pinnedRoot -or
            (Resolve-Path -LiteralPath $ExportManifest).Path -ne $pinnedManifest)) {
            throw 'Outdated/unselected QA snapshot refused. Use the pinned checkpoint; promote a new verified checkpoint explicitly.'
        }
        $ImportPath=$pinnedRoot;$ExportManifest=$pinnedManifest
    }
    if ($ImportPath) {
        $ImportPath=Assert-PfaExport $ImportPath $ExportManifest -RequireOriginalAccounts
        $ExportManifest=(Resolve-Path -LiteralPath $ExportManifest).Path
    }
    return [pscustomobject]@{ImportPath=$ImportPath;ExportManifest=$ExportManifest}
}

function Assert-PfaExport([string]$ImportPath, [string]$ExportManifest, [switch]$RequireOriginalAccounts) {
    if (-not $ImportPath -or -not $ExportManifest) {
        throw 'Cold QA startup requires -ImportPath and -ExportManifest. Empty QA startup is forbidden.'
    }
    $root=(Resolve-Path -LiteralPath $ImportPath -ErrorAction Stop).Path.TrimEnd('\','/')
    $null=Require-File (Join-Path $root 'firebase-export-metadata.json')
    $proof=Get-Content -LiteralPath $ExportManifest -Raw | ConvertFrom-Json
    if ($proof.project -ne 'demo-axiora-01' -or $proof.status -ne 'VERIFIED') {
        throw 'Export manifest must declare project demo-axiora-01 and status VERIFIED.'
    }
    # Existing verified recovery reports use newExportInventory. New manifests
    # may use files: {"relative/path": "sha256"}. Neither is generated on startup.
    $inventory=if ($proof.PSObject.Properties['newExportInventory']) {$proof.newExportInventory} else {$proof.files}
    $entries=@($inventory.PSObject.Properties)
    $actual=@(Get-ChildItem -LiteralPath $root -Recurse -File -Force)
    if (-not $entries.Count -or $actual.Count -ne $entries.Count) {throw 'Export inventory is incomplete or contains unexpected files.'}
    if (@(Get-Item -LiteralPath $root; Get-ChildItem -LiteralPath $root -Recurse -Force) |
        Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }) {throw 'Export links/junctions are forbidden.'}
    $seen=@{}
    foreach($entry in $entries) {
        $path=[IO.Path]::GetFullPath((Join-Path $root $entry.Name))
        if ([IO.Path]::IsPathRooted($entry.Name) -or -not $path.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase) -or
            $seen.ContainsKey($path) -or [string]$entry.Value -notmatch '^[a-fA-F0-9]{64}$') {throw 'Unsafe or duplicate export inventory path/hash.'}
        $seen[$path]=$true
        if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $entry.Value) {throw "Export SHA256 mismatch: $($entry.Name)"}
    }
    $metadata=Get-Content -LiteralPath (Join-Path $root 'firebase-export-metadata.json') -Raw | ConvertFrom-Json
    foreach($name in @('auth','firestore','storage')) {
        if (-not $metadata.PSObject.Properties[$name]) {throw "Export is missing $name data."}
        $path=[IO.Path]::GetFullPath((Join-Path $root $metadata.$name.path))
        if (-not $path.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $path -PathType Container)) {throw "Unsafe $name export path."}
    }
    $accounts=Get-Content -LiteralPath (Join-Path $root ($metadata.auth.path+'/accounts.json')) -Raw | ConvertFrom-Json
    foreach($email in @('qa-admin@axiora.test','qa-driver@axiora.test')) {
        if (-not $RequireOriginalAccounts) {continue}
        if (-not @($accounts.users | Where-Object email -eq $email).Count) {throw "Verified export lacks original QA account $email. No services started; no accounts created."}
    }
    return $root
}

function Get-PfaChain([int]$ProcessId) {
    $p=Get-PfaProcess $ProcessId
    for($i=0; $p -and $i -lt 10; $i++) {
        $p
        $parent=Get-PfaProcess $p.ParentProcessId
        if (-not $parent -or $parent.CreationDate -gt $p.CreationDate) {break}
        $p=$parent
    }
}

function Assert-PfaFirebaseRouting {
    $chain=@(Get-CimInstance Win32_Process)
    $cli=@($chain | Where-Object { $_.Name -eq 'node.exe' -and $_.CommandLine -match 'firebase-tools' -and $_.CommandLine -match 'emulators:start' -and
        $_.CommandLine -match '--project[ ="]+demo-axiora-01(?:["\s]|$)' -and $_.CommandLine -match 'firebase.qa.json' })
    if ($cli.Count -ne 1) {throw 'Cannot uniquely prove running Firebase CLI targets demo-axiora-01 with firebase.qa.json. Nothing restarted.'}
    foreach($port in @(9099,8085,5001,9199,4400)) {
        $null=Test-LocalTcpPort -Port $port
        $other=Get-Listener $port
        if ($other -and -not @((Get-PfaChain $other.OwningProcess) | Where-Object ProcessId -eq $cli[0].ProcessId).Count) {
            throw "QA port $port does not belong to the verified emulator suite."
        }
    }
    foreach($jar in @('cloud-firestore-emulator','cloud-storage-rules-runtime')) {
        $java=@($chain | Where-Object { $_.Name -eq 'java.exe' -and $_.CommandLine -like "*$jar*" -and
            @((Get-PfaChain $_.ProcessId) | Where-Object ProcessId -eq $cli[0].ProcessId).Count })
        if ($java.Count -ne 1 -or $java[0].ExecutablePath -ne 'C:\Program Files\Java\jdk-21.0.12\bin\java.exe') {throw "QA Java 21 is not verified for $jar."}
    }
    Write-Host 'Firebase routing: demo-axiora-01; effective Java: JDK 21.'
}

function Assert-PfaServiceRouting([string]$Service, [int]$Port) {
    $listener=Get-Listener $Port
    if (-not $listener) {
        # Windows TCP snapshots can omit active entries. Probe before classifying
        # a service as missing; use a unique workspace process as a fallback.
        $null=Test-LocalTcpPort -Port $Port
        $needle=if ($Service -eq 'admin') {'axiora-admin-main/axiora-admin-frontend/node_modules/@angular/cli/bin/ng.js'} elseif ($Service -eq 'ocr') {'document_ai/app.py'} else {'damage_ai/app.py'}
        $needle=(Join-Path $script:PfaRoot $needle).Replace('/','\')
        $candidates=@(Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -and
            $_.Name -in @('python.exe','node.exe') -and $_.CommandLine.Replace('/','\').IndexOf($needle,[StringComparison]::OrdinalIgnoreCase) -ge 0 })
        # Windows venv redirectors can spawn the base Python with the same args.
        $candidates=@($candidates | Where-Object { $candidate=$_; -not @($candidates | Where-Object ParentProcessId -eq $candidate.ProcessId).Count })
        if ($candidates.Count -ne 1) {throw "Cannot identify unique $Service process on $Port. Nothing restarted."}
        $listener=[pscustomobject]@{OwningProcess=$candidates[0].ProcessId}
    }
    if ($Service -eq 'admin') {
        $p=Get-PfaProcess $listener.OwningProcess
        $marker=Join-Path $script:PfaRoot 'axiora-admin-main/axiora-admin-frontend/node_modules/@angular/cli/bin/ng.js'
        if (-not $p.CommandLine -or $p.CommandLine.Replace('/','\').IndexOf($marker.Replace('/','\'),[StringComparison]::OrdinalIgnoreCase) -lt 0 -or
            $p.CommandLine -notmatch '--configuration[ ="]+development(?:["\s]|$)') {throw 'Admin is not the workspace development server. Nothing restarted.'}
        $envFile=Join-Path $script:PfaRoot 'axiora-admin-main/axiora-admin-frontend/src/environments/environment.ts'
        $config=Get-Content -LiteralPath $envFile -Raw
        if ($config -notmatch 'enabled:\s*true' -or $config -notmatch "projectId:\s*'demo-axiora-01'") {throw 'Admin QA source configuration mismatch.'}
        if ((Get-Item -LiteralPath $envFile).LastWriteTimeUtc -gt $p.CreationDate.ToUniversalTime()) {throw 'Admin environment changed since startup; cannot verify served QA configuration. Nothing restarted.'}
        return
    }
    # Read only selected nonsecret variables from the actual Python listener.
    # psutil is already installed with Damage AI; fail closed if unavailable.
    $python=Join-Path $script:PfaRoot 'damage_ai/.venv/Scripts/python.exe'
    $code='import json,sys,psutil; p=psutil.Process(int(sys.argv[1])); e=p.environ(); keys=["GCLOUD_PROJECT","GOOGLE_CLOUD_PROJECT","GOOGLE_CLOUD_QUOTA_PROJECT","AXIORA_FIREBASE_PROJECT_ID","FIREBASE_AUTH_EMULATOR_HOST","FIRESTORE_EMULATOR_HOST","FIREBASE_STORAGE_EMULATOR_HOST","AXIORA_AUTH_TEST_MODE","OCR_PORT","API_PORT"]; print(json.dumps({"env":{k:e.get(k) for k in keys},"credentials":bool(e.get("GOOGLE_APPLICATION_CREDENTIALS") or e.get("AXIORA_FIREBASE_CREDENTIALS")),"cmd":p.cmdline()}))'
    $raw=$code | & $python - $listener.OwningProcess
    if ($LASTEXITCODE -ne 0) {throw "Cannot inspect $Service runtime environment; Damage venv requires psutil. Nothing restarted."}
    $result=$raw | ConvertFrom-Json
    $expected=@{GCLOUD_PROJECT='demo-axiora-01';GOOGLE_CLOUD_PROJECT='demo-axiora-01';GOOGLE_CLOUD_QUOTA_PROJECT='demo-axiora-01';AXIORA_FIREBASE_PROJECT_ID='demo-axiora-01';FIREBASE_AUTH_EMULATOR_HOST='127.0.0.1:9099';FIRESTORE_EMULATOR_HOST='127.0.0.1:8085';FIREBASE_STORAGE_EMULATOR_HOST='127.0.0.1:9199';AXIORA_AUTH_TEST_MODE='0'}
    foreach($key in $expected.Keys) {if ($result.env.$key -ne $expected[$key]) {throw "$Service runtime QA mismatch: $key. Nothing restarted."}}
    $portKey=if ($Service -eq 'ocr') {'OCR_PORT'} else {'API_PORT'}
    if ($result.env.$portKey -ne [string]$Port) {throw "$Service runtime port mismatch. Nothing restarted."}
    $folder=if ($Service -eq 'ocr') {'document_ai'} else {'damage_ai'}
    $entry=Join-Path $script:PfaRoot "$folder/app.py"
    if ($result.credentials -or -not @($result.cmd | Where-Object { $_.Replace('/','\') -eq $entry.Replace('/','\') }).Count) {throw "$Service credentials/entry point are not QA-safe."}
}

function Assert-PfaTriggers {
    $backends=Invoke-RestMethod 'http://127.0.0.1:5001/backends' -TimeoutSec 5
    $json=$backends | ConvertTo-Json -Depth 30
    foreach($name in @('onConstatSubmitted','onConstatAccepted')) {
        if ($json -notmatch ('"'+$name+'"')) {throw "Functions trigger $name is not registered. Nothing restarted."}
    }
    Write-Host 'Firestore triggers registered: onConstatSubmitted, onConstatAccepted.'
}

function Ensure-PfaService($State, [string]$Name, [int]$Port, [string]$Url, [string]$Kind, [string]$Directory, [switch]$CheckOnly) {
    $reachable=$false
    try {$reachable=Test-LocalTcpPort -Port $Port} catch {}
    if ((Get-Listener $Port) -or $reachable) {
        Assert-PfaServiceRouting $Name $Port
        if (-not (Test-ServiceHealth $Url $Kind)) {throw "$Name occupies port $Port but is unhealthy. Nothing restarted; inspect logs/pfa/$Name.log."}
        Write-Host "REUSED $Name on $Port (QA verified)."
    } elseif ($CheckOnly) {throw "$Name missing on $Port; CheckOnly starts nothing."}
    else {
        Start-PfaWorker $State $Name @($Port) $Directory
        Wait-PfaHealth $Name $Url $Kind
        Assert-PfaServiceRouting $Name $Port
    }
}

function Assert-PfaFirebaseStopped {
    foreach($port in @(9099,8085,5001,9199,4400,4500,9150,9299,9499)) {
        $reachable=$false
        try {$reachable=Test-LocalTcpPort -Port $port -TimeoutMilliseconds 250} catch {}
        if ((Get-Listener $port) -or $reachable) {throw "Firebase port $port is occupied. No import/start/restart is permitted against an active or partial suite."}
    }
}

function Test-PfaRunningAndroid([string]$DeviceId) {
    $adb=Get-PfaAdb
    $devices=@(Get-AndroidDevices $adb)
    if (-not $DeviceId) {
        if ($devices.Count -gt 1) {throw 'Multiple Android devices: specify -DeviceId.'}
        if ($devices.Count) {$DeviceId=$devices[0]}
    }
    if (-not $DeviceId -or $DeviceId -notin $devices) {return $false}
    $appPid=(& $adb -s $DeviceId shell pidof com.example.smart_constat 2>$null | Out-String).Trim()
    if (-not $appPid) {return $false}
    $packagePath=(& $adb -s $DeviceId shell pm path com.example.smart_constat | Out-String).Trim()
    if ($packagePath -notmatch '^package:(/[^\r\n]+/base.apk)$') {throw 'Cannot verify installed Android APK. App left running.'}
    $installedHash=(& $adb -s $DeviceId shell sha256sum $Matches[1] | Out-String).Split(' ')[0].Trim()
    if ($LASTEXITCODE -ne 0 -or $installedHash -notmatch '^[a-fA-F0-9]{64}$') {throw 'Cannot hash installed Android APK. App left running.'}
    $verified=$false
    foreach($file in @(Get-ChildItem -LiteralPath $script:PfaLogs -Filter '*-android.json')) {
        $marker=Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json
        if ($marker.qa -ne $true -or $marker.deviceId -ne $DeviceId -or $marker.package -ne 'com.example.smart_constat') {continue}
        if ($marker.PSObject.Properties['apkSha256'] -and $marker.PSObject.Properties['project'] -and
            $marker.project -eq 'demo-axiora-01' -and $marker.apkSha256 -eq $installedHash) {$verified=$true}
        # Compatibility with the already verified QA run, before hash-bearing markers.
        $run=$file.BaseName -replace '-android$',''
        $evidence=Join-Path $script:PfaLogs "qa-startup-$run/flutter-runtime-summary.json"
        if (Test-Path -LiteralPath $evidence) {
            $summary=Get-Content -LiteralPath $evidence -Raw | ConvertFrom-Json
            if ($summary.apkSha256 -eq $installedHash -and $summary.aiEndpointsLocal -eq $true -and
                $summary.qaConfigurationEvidence -match 'QA dart-defines') {$verified=$true}
        }
    }
    if (-not $verified) {throw 'Running Android app has no matching QA APK evidence. App left untouched; explicit rebuild approval required.'}
    Write-Host "REUSED Flutter Android on $DeviceId (installed QA APK verified)."
    return $true
}
