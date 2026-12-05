[CmdletBinding()]
param(
    [string]$DeviceId = '',
    [string]$AvdName = 'Pixel_5',
    [int]$AdminPort = 4201,
    [ValidateSet('real', 'qa')]
    [string]$FirebaseMode = 'real',
    [switch]$SkipMobile,
    [switch]$SkipAdmin,
    [switch]$RestartBackends,
    [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'
$mobileRoot = $PSScriptRoot
$projectsRoot = $mobileRoot
$ocrRoot = Join-Path $projectsRoot 'document_ai'
$damageRoot = Join-Path $projectsRoot 'damage_ai'
$adminRoot = Join-Path $projectsRoot 'axiora-admin-main/axiora-admin-frontend'
$logRoot = Join-Path $mobileRoot 'build/launcher'
$qaProject = 'demo-axiora-01'
$firebaseProject = if ($FirebaseMode -eq 'qa') { $qaProject } else { 'axiora-01' }
$adminConfiguration = if ($FirebaseMode -eq 'qa') { 'development' } else { 'production' }

. (Join-Path $PSScriptRoot 'tool/launcher_common.ps1')

Write-Host 'Starting Axiora projects...' -ForegroundColor Cyan
$mobileEnv = Read-EnvironmentFile (Join-Path $mobileRoot '.env')
$ocrEnv = Read-EnvironmentFile (Join-Path $ocrRoot '.env')
$damageEnv = Read-EnvironmentFile (Join-Path $damageRoot '.env')
$ocrPort = Get-ServicePort $ocrEnv 'OCR_PORT' 5050
$damagePort = Get-ServicePort $damageEnv 'API_PORT' 5051
if (@($ocrPort, $damagePort, $AdminPort | Select-Object -Unique).Count -ne 3) {
    throw 'OCR, damage, and admin must use different ports.'
}
Check-MobileEndpoint $mobileEnv 'OCR_API_BASE_URL' $ocrPort
Check-MobileEndpoint $mobileEnv 'DAMAGE_API_BASE_URL' $damagePort
if ($mobileEnv['APP_FLAVOR'] -ne 'dev') { throw 'Set APP_FLAVOR=dev in the mobile .env for local HTTP.' }

$projectIds = @([regex]::Matches([IO.File]::ReadAllText((Join-Path $mobileRoot 'lib/firebase_options.dart')),
    "projectId:\s*'([^']+)'") | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
if ($projectIds.Count -ne 1 -or $projectIds[0] -ne 'axiora-01') {
    throw 'The mobile Firebase configuration must use axiora-01.'
}
foreach ($config in @($ocrEnv, $damageEnv)) {
    foreach ($key in @('AXIORA_FIREBASE_PROJECT_ID', 'GOOGLE_CLOUD_PROJECT', 'GCLOUD_PROJECT')) {
        if ($config.ContainsKey($key) -and $config[$key] -ne $projectIds[0]) {
            throw "Backend $key differs from the mobile Firebase project. Correct its .env first."
        }
    }
    # Child processes receive saved settings without putting secrets on command lines.
    $config['GOOGLE_CLOUD_PROJECT'] = $firebaseProject
    $config['GCLOUD_PROJECT'] = $firebaseProject
    $config['GOOGLE_CLOUD_QUOTA_PROJECT'] = $firebaseProject
    $config['AXIORA_FIREBASE_PROJECT_ID'] = $firebaseProject
    $config['FIREBASE_AUTH_EMULATOR_HOST'] = if ($FirebaseMode -eq 'qa') { '127.0.0.1:9099' } else { $null }
    $config['FIRESTORE_EMULATOR_HOST'] = if ($FirebaseMode -eq 'qa') { '127.0.0.1:8085' } else { $null }
    $config['FIREBASE_STORAGE_EMULATOR_HOST'] = if ($FirebaseMode -eq 'qa') { '127.0.0.1:9199' } else { $null }
    $config['AXIORA_AUTH_TEST_MODE'] = '0'
    $config['PYTHONUNBUFFERED'] = '1'
}
$ocrEnv['OCR_HOST'] = '0.0.0.0'
$ocrEnv['OCR_PORT'] = [string]$ocrPort
$damageEnv['API_HOST'] = '0.0.0.0'
$damageEnv['API_PORT'] = [string]$damagePort
$ocrPython = Require-File (Join-Path $ocrRoot '.venv/Scripts/python.exe')
$damagePython = Require-File (Join-Path $damageRoot '.venv/Scripts/python.exe')
$ocrEntry = Require-File (Join-Path $ocrRoot 'app.py')
$damageEntry = Require-File (Join-Path $damageRoot 'app.py')
foreach ($model in @(@('DAMAGE_MODEL_PATH', 'models/damage_best.pt'), @('PANEL_MODEL_PATH', 'models/panel_best.pt'))) {
    $modelPath = Join-Path $damageRoot $model[1]
    if ($damageEnv.ContainsKey($model[0])) {
        $modelPath = $damageEnv[$model[0]]
        if (-not [IO.Path]::IsPathRooted($modelPath)) { $modelPath = Join-Path $damageRoot $modelPath }
    }
    $null = Require-File $modelPath
}

if (-not $SkipAdmin) {
    $node = Find-Executable 'node.exe'
    $npm = Find-Executable 'npm.cmd'
    $null = Require-File (Join-Path $adminRoot 'package-lock.json')
    $adminCli = Join-Path $adminRoot 'node_modules/@angular/cli/bin/ng.js'
}
if (-not $SkipMobile) {
    $flutter = Find-Executable 'flutter.bat' 'C:/flutter/bin/flutter.bat'
    $sdkRoot = $env:ANDROID_SDK_ROOT
    if (-not $sdkRoot) { $sdkRoot = $env:ANDROID_HOME }
    if (-not $sdkRoot) { $sdkRoot = Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
    $adb = Find-Executable 'adb.exe' (Join-Path $sdkRoot 'platform-tools/adb.exe')
    $emulator = Join-Path $sdkRoot 'emulator/emulator.exe'
}
if ($CheckOnly) {
    Write-Host 'Configuration and required runtime paths are valid.' -ForegroundColor Green
    Write-Host "OCR: http://10.0.2.2:$ocrPort | Damage: http://10.0.2.2:$damagePort"
    Write-Host "Firebase mode: $FirebaseMode | Project: $firebaseProject"
    if (-not $SkipAdmin) { Write-Host "Admin: http://localhost:$AdminPort ($adminConfiguration)" }
    return
}

$null = New-Item -ItemType Directory -Path $logRoot -Force
$modeMarker = Join-Path $logRoot 'firebase-mode.txt'
$savedMode = if (Test-Path -LiteralPath $modeMarker) { (Get-Content -LiteralPath $modeMarker -Raw).Trim() } else { '' }
if ($savedMode -ne $FirebaseMode) {
    # Owned AI backend processes must reload Firebase verification settings when
    # switching modes. Their API/model code and service ports stay unchanged.
    $RestartBackends = $true
}
if ($FirebaseMode -eq 'qa') {
    $hub = $null
    try { $hub = Invoke-RestMethod 'http://127.0.0.1:4400/emulators' -TimeoutSec 2 } catch {}
    if (-not $hub) {
        foreach ($port in @(9099, 8085, 5001, 9199, 4400)) {
            if (Get-Listener $port) { throw "QA port $port is already occupied. No process was stopped." }
        }
        $qaLauncher = Require-File (Join-Path $mobileRoot 'tool/start_qa_emulators.ps1')
        Start-BackgroundService 'firebase-qa' (Find-Executable 'powershell.exe') `
            @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $qaLauncher, '-ProjectId', $qaProject) `
            $mobileRoot @{}
        $deadline = [DateTime]::UtcNow.AddSeconds(120)
        do {
            try { $hub = Invoke-RestMethod 'http://127.0.0.1:4400/emulators' -TimeoutSec 2 } catch {}
            if ($hub) { break }
            Start-Sleep -Seconds 1
        } while ([DateTime]::UtcNow -lt $deadline)
    }
    Wait-QAEmulators -ProjectId $qaProject -TimeoutSeconds 240

}
Ensure-Service 'ocr' $ocrPort '/api/documents/health' 'ocr' $ocrPython @($ocrEntry) $ocrRoot $ocrEnv `
    @((Join-Path $ocrRoot '.env'), $ocrEntry, (Join-Path $ocrRoot 'axiora_security.py')) $ocrEntry
Ensure-Service 'damage' $damagePort '/health' 'damage' $damagePython @($damageEntry) $damageRoot $damageEnv `
    @((Join-Path $damageRoot '.env'), $damageEntry, (Join-Path $damageRoot 'api/app.py'), (Join-Path $damageRoot 'pipeline/engine.py'), (Join-Path $damageRoot 'estimator/panel_cost.py'), (Join-Path $damageRoot 'api/security.py')) $damageEntry
[IO.File]::WriteAllText($modeMarker, $FirebaseMode)

if (-not $SkipAdmin) {
    if (-not (Test-Path -LiteralPath $adminCli)) {
        Write-Host 'Installing the admin dependencies from package-lock.json...'
        Push-Location -LiteralPath $adminRoot
        try {
            & $npm ci
            if ($LASTEXITCODE -ne 0) { throw 'Admin npm ci failed.' }
        } finally { Pop-Location }
    }
    # Both clients use the selected real project or the same local QA namespace.
    Ensure-Service 'admin' $AdminPort '/' '' $node `
        @($adminCli, 'serve', '--configuration', $adminConfiguration, '--host', '127.0.0.1', '--port', [string]$AdminPort) `
        $adminRoot @{} @() $adminCli ('--configuration[ ="]+' + $adminConfiguration)
}

if (-not $SkipMobile) {
    $readyDevices = @(Get-AndroidDevices $adb)
    if (-not $DeviceId) {
        $androidEmulators = @($readyDevices | Where-Object { $_ -like 'emulator-*' })
        if ($androidEmulators.Count -gt 1) { throw 'Multiple Android emulators are running. Use -DeviceId emulator-5554.' }
        if ($androidEmulators.Count -eq 1) { $DeviceId = $androidEmulators[0] }
        else {
            $null = Require-File $emulator
            $avds = @(& $emulator -list-avds)
            if ($AvdName -notin $avds) { throw "Android AVD '$AvdName' does not exist. Use -AvdName with an installed AVD." }
            Write-Host "Starting Android emulator $AvdName..."
            # This is the interactive emulator window used to operate the app.
            $null = Start-Process -FilePath $emulator -ArgumentList @('-avd', $AvdName) -WindowStyle Normal -PassThru
        }
    }
    $bootDeadline = [DateTime]::UtcNow.AddSeconds(180)
    $booted = $false
    while ([DateTime]::UtcNow -lt $bootDeadline) {
        $readyDevices = @(Get-AndroidDevices $adb)
        if (-not $DeviceId) { $DeviceId = $readyDevices | Where-Object { $_ -like 'emulator-*' } | Select-Object -First 1 }
        if ($DeviceId -and $DeviceId -in $readyDevices) {
            $boot = & $adb -s $DeviceId shell getprop sys.boot_completed 2>$null
            if (($boot -join '').Trim() -eq '1') { $booted = $true; break }
        }
        Start-Sleep -Seconds 1
    }
    if (-not $booted) { throw 'Android did not finish booting. Start the emulator, then run this script again.' }
    Write-Host 'Building the mobile app with the saved .env...'
    Push-Location -LiteralPath $mobileRoot
    try {
        $firebaseDefines = if ($FirebaseMode -eq 'qa') {
            @('--dart-define=USE_FIREBASE_EMULATORS=true', '--dart-define=FIREBASE_EMULATOR_PROJECT_ID=demo-axiora-01', '--dart-define=FIREBASE_EMULATOR_HOST=10.0.2.2')
        } else { @('--dart-define=USE_FIREBASE_EMULATORS=false') }
        & $flutter build apk --debug -t lib/main.dart @firebaseDefines *> (Join-Path $logRoot 'mobile-build.log')
        if ($LASTEXITCODE -ne 0) { throw "Flutter build failed. Check $logRoot\mobile-build.log." }
        $apk = Join-Path $mobileRoot 'build/app/outputs/flutter-apk/app-debug.apk'
        & $adb -s $DeviceId install -r $apk
        if ($LASTEXITCODE -ne 0) { throw 'Android APK installation failed.' }
        & $adb -s $DeviceId shell input keyevent 224
        & $adb -s $DeviceId shell wm dismiss-keyguard
        & $adb -s $DeviceId shell am start -n com.example.smart_constat/.MainActivity
        if ($LASTEXITCODE -ne 0) { throw 'Android could not launch Smart Constat.' }
    } finally { Pop-Location }
}

Write-Host ''
Write-Host 'Axiora is ready.' -ForegroundColor Green
Write-Host "Firebase: $firebaseProject ($FirebaseMode)"
if ($FirebaseMode -eq 'real') {
    Write-Host 'Production Storage and Cloud Functions are unavailable on the current Spark setup. Full workflow QA requires -FirebaseMode qa.'
}
Write-Host "OCR: http://10.0.2.2:$ocrPort"
Write-Host "Damage: http://10.0.2.2:$damagePort"
if (-not $SkipAdmin) { Write-Host "Admin: http://localhost:$AdminPort" }
Write-Host "Logs: $logRoot"
