param(
    [Parameter(Mandatory=$true)][ValidateSet('firebase','ocr','damage','admin','flutter')][string]$Service,
    [Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{32}$')][string]$RunId,
    [string]$DeviceId = '',
    [string]$AvdName = '',
    [string]$ImportPath = '',
    [string]$ExportManifest = ''
)
. (Join-Path $PSScriptRoot 'pfa_common.ps1')
$log = Join-Path $script:PfaLogs "$Service.log"
function Write-SafeLog($Value) {
    $text = [string]$Value
    # Native tool diagnostics may include local debugger auth URLs or JWTs.
    $text = $text -replace '(?i)(Bearer\s+)[^\s"'']+', '$1[REDACTED]'
    $text = $text -replace 'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*', '[REDACTED_JWT]'
    $text = $text -replace '(?i)((?:password|idToken|refreshToken|access_token|authCode)\s*[=:]\s*)[^\s,;]+', '$1[REDACTED]'
    $text = $text -replace '(https?://(?:127\.0\.0\.1|localhost):\d+/)[A-Za-z0-9_=-]{12,}(/?)', '$1[REDACTED]$2'
    Add-Content -LiteralPath $log -Value $text -Encoding UTF8
}
try {
    Set-Content -LiteralPath $log -Value "AXIORA PFA $Service | local QA demo-axiora-01" -Encoding UTF8
    # Windows PowerShell represents native stderr as ErrorRecord even for benign
    # Python/Node warnings. Explicit exit-code checks remain authoritative.
    $ErrorActionPreference = 'Continue'
    $env:GCLOUD_PROJECT='demo-axiora-01'; $env:GOOGLE_CLOUD_PROJECT='demo-axiora-01'
    $env:GOOGLE_CLOUD_QUOTA_PROJECT='demo-axiora-01'; $env:AXIORA_FIREBASE_PROJECT_ID='demo-axiora-01'
    $env:FIREBASE_AUTH_EMULATOR_HOST='127.0.0.1:9099'; $env:FIRESTORE_EMULATOR_HOST='127.0.0.1:8085'
    $env:FIREBASE_STORAGE_EMULATOR_HOST='127.0.0.1:9199'; $env:AXIORA_AUTH_TEST_MODE='0'
    $env:PYTHONUNBUFFERED='1'; $env:CI='true'; $env:NG_CLI_ANALYTICS='false'
    $env:GOOGLE_APPLICATION_CREDENTIALS=$null; $env:AXIORA_FIREBASE_CREDENTIALS=$null
    switch ($Service) {
        'firebase' {
            Set-Location -LiteralPath $script:PfaMobile
            # Preserve the existing QA helper, configuration, discovery timeout and MFA behavior.
            & (Join-Path $PSScriptRoot 'start_qa_emulators.ps1') -ProjectId 'demo-axiora-01' -ImportPath $ImportPath -ExportManifest $ExportManifest *>&1 | ForEach-Object { Write-SafeLog $_ }
        }
        { $_ -in @('ocr','damage') } {
            $folder = if ($Service -eq 'ocr') { 'document_ai' } else { 'damage_ai' }
            $directory = Join-Path $script:PfaRoot $folder
            # .env credentials stay in memory, not PID state or command arguments.
            $values=Read-EnvironmentFile (Join-Path $directory '.env')
            foreach($credentialKey in @('GOOGLE_APPLICATION_CREDENTIALS','AXIORA_FIREBASE_CREDENTIALS')) {
                if ($values.ContainsKey($credentialKey) -and $values[$credentialKey]) {throw "QA refuses explicit Firebase credentials in $folder/.env ($credentialKey)."}
            }
            foreach ($key in $values.Keys) {
                if ($key -notin @('GOOGLE_APPLICATION_CREDENTIALS','AXIORA_FIREBASE_CREDENTIALS','GCLOUD_PROJECT','GOOGLE_CLOUD_PROJECT','GOOGLE_CLOUD_QUOTA_PROJECT','AXIORA_FIREBASE_PROJECT_ID','FIREBASE_AUTH_EMULATOR_HOST','FIRESTORE_EMULATOR_HOST','FIREBASE_STORAGE_EMULATOR_HOST','AXIORA_AUTH_TEST_MODE')) {
                    [Environment]::SetEnvironmentVariable($key,$values[$key],'Process')
                }
            }
            Set-Location -LiteralPath $directory
            if ($Service -eq 'ocr') { $env:OCR_HOST='0.0.0.0';$env:OCR_PORT='5050';$entry=Join-Path $directory 'app.py' }
            else { $env:API_HOST='0.0.0.0';$env:API_PORT='5051';$env:API_DEBUG='false';$env:DAMAGE_DEVICE='cpu';$entry=Join-Path $directory 'app.py' }
            & (Join-Path $directory '.venv/Scripts/python.exe') $entry *>&1 | ForEach-Object { Write-SafeLog $_ }
        }
        'admin' {
            Set-Location -LiteralPath (Join-Path $script:PfaRoot 'axiora-admin-main/axiora-admin-frontend')
            $cli=Join-Path (Get-Location).Path 'node_modules/@angular/cli/bin/ng.js'
            & (Find-Executable 'node.exe') $cli serve --configuration development --host 127.0.0.1 --port 4202 --no-open *>&1 | ForEach-Object { Write-SafeLog $_ }
        }
        'flutter' {
            Set-Location -LiteralPath $script:PfaMobile
            $flutter=Find-Executable 'flutter.bat' 'C:/flutter/bin/flutter.bat'
            $adb=Get-PfaAdb
            $deviceJson=(& $flutter devices --machine | Out-String)
            if ($LASTEXITCODE -ne 0) { throw 'flutter devices failed.' }
            $allDevices=ConvertFrom-Json -InputObject $deviceJson
            $devices=@($allDevices | Where-Object { $_.targetPlatform -like 'android-*' })
            if ($DeviceId) { $selected=$devices | Where-Object id -eq $DeviceId | Select-Object -First 1 }
            else {
                $selected=$devices | Where-Object id -eq 'emulator-5554' | Select-Object -First 1
                if (-not $selected) { $selected=$devices | Sort-Object @{e={$_.emulator};Descending=$true},id | Select-Object -First 1 }
            }
            if (-not $selected) {
                $sdk=Split-Path -Parent (Split-Path -Parent $adb)
                $emulator=Require-File (Join-Path $sdk 'emulator/emulator.exe')
                $avds=@(& $emulator -list-avds)
                if ($AvdName -and $AvdName -notin $avds) { throw "Requested AVD is unavailable: $AvdName" }
                if (-not $AvdName) { $AvdName=if ('Pixel_5' -in $avds) { 'Pixel_5' } else { $avds | Select-Object -First 1 } }
                if (-not $AvdName) { throw 'ANDROID NOT_AVAILABLE: connect an Android device or create an AVD.' }
                # User explicitly requested the Android emulator/device window.
                Start-Process -FilePath $emulator -ArgumentList @('-avd',$AvdName) -WindowStyle Normal | Out-Null
                $deadline=[DateTime]::UtcNow.AddSeconds(240)
                do {
                    $ready=@(Get-AndroidDevices $adb)
                    $candidate=if ($DeviceId) { $ready | Where-Object {$_ -eq $DeviceId} | Select-Object -First 1 } else { $ready | Where-Object {$_ -like 'emulator-*'} | Select-Object -First 1 }
                    if ($candidate) {
                        $boot=(& $adb -s $candidate shell getprop sys.boot_completed 2>$null | Out-String).Trim()
                        if ($boot -eq '1') { $selected=[pscustomobject]@{id=$candidate;emulator=$true};break }
                    }
                    Start-Sleep -Seconds 2
                } while ([DateTime]::UtcNow -lt $deadline)
            }
            if (-not $selected) { throw 'Android did not finish booting within 240 seconds.' }
            $DeviceId=$selected.id
            $hostName=if ($selected.emulator) { '10.0.2.2' } else { '127.0.0.1' }
            if (-not $selected.emulator) {
                foreach ($port in @(9099,8085,5001,9199,5050,5051)) {
                    & $adb -s $DeviceId reverse "tcp:$port" "tcp:$port" 2>&1 | ForEach-Object { Write-SafeLog $_ }
                    if ($LASTEXITCODE -ne 0) { throw "ADB reverse failed for physical-device port $port." }
                }
            }
            $buildDir=Join-Path $script:PfaMobile 'build/pfa'
            New-Item -ItemType Directory -Path $buildDir -Force | Out-Null
            $envPath=Join-Path $script:PfaMobile '.env'
            $backup=Join-Path $buildDir "$RunId-mobile.env"
            $original=[IO.File]::ReadAllBytes($envPath)
            [IO.File]::WriteAllBytes($backup,$original)
            try {
                # Use the existing bundled .env mechanism; never change application logic.
                $text=[Text.Encoding]::UTF8.GetString($original)
                $text=$text -replace '(?m)^OCR_API_BASE_URL=.*$', "OCR_API_BASE_URL=http://${hostName}:5050"
                $text=$text -replace '(?m)^DAMAGE_API_BASE_URL=.*$', "DAMAGE_API_BASE_URL=http://${hostName}:5051"
                [IO.File]::WriteAllText($envPath,$text,(New-Object Text.UTF8Encoding($false)))
                & $flutter build apk --debug --no-pub -t lib/main.dart --dart-define=USE_FIREBASE_EMULATORS=true --dart-define=FIREBASE_EMULATOR_PROJECT_ID=demo-axiora-01 "--dart-define=FIREBASE_EMULATOR_HOST=$hostName" *>&1 | ForEach-Object { Write-SafeLog $_ }
                if ($LASTEXITCODE -ne 0) { throw 'Flutter QA build failed.' }
            } finally { Restore-PfaMobileEnv $RunId }
            $apk=Require-File (Join-Path $script:PfaMobile 'build/app/outputs/flutter-apk/app-debug.apk')
            & $adb -s $DeviceId install -r $apk 2>&1 | ForEach-Object { Write-SafeLog $_ }
            if ($LASTEXITCODE -ne 0) { throw 'Android APK install failed.' }
            & $adb -s $DeviceId shell am start -n com.example.smart_constat/.MainActivity 2>&1 | ForEach-Object { Write-SafeLog $_ }
            if ($LASTEXITCODE -ne 0) { throw 'Android app launch failed.' }
            $deadline=[DateTime]::UtcNow.AddSeconds(30);$appId=''
            do { $appId=(& $adb -s $DeviceId shell pidof com.example.smart_constat 2>$null | Out-String).Trim();if($appId){break};Start-Sleep -Seconds 1 } while([DateTime]::UtcNow -lt $deadline)
            if (-not $appId) { throw 'Flutter app process was not detected.' }
            [pscustomobject]@{deviceId=$DeviceId;appPid=$appId;hostName=$hostName;package='com.example.smart_constat';qa=$true;project='demo-axiora-01';apkSha256=(Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $script:PfaLogs "$RunId-android.json") -Encoding UTF8
            Write-SafeLog 'Flutter Android RUNNING (local QA).'
            while ($true) { Start-Sleep -Seconds 5 }
        }
    }
    if ($LASTEXITCODE -ne 0) { throw "$Service process exited with code $LASTEXITCODE." }
} catch {
    Write-SafeLog "FAILED: $($_.Exception.Message)"
    Set-Content -LiteralPath (Join-Path $script:PfaLogs "$RunId-$Service.failed") -Value 'FAILED' -Encoding ASCII
    exit 1
}
