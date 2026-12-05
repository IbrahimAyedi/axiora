# Windows PowerShell 5.1. Manual E2E only; never provisions or migrates a database.
[CmdletBinding()]
param([switch]$Check, [switch]$Stop, [string]$RealDocumentsDevice)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
$workspace = $PSScriptRoot
$local = Join-Path $workspace '.local/flutter-e2e'
$cluster = Join-Path $local 'cluster'
$stateFile = Join-Path $local 'launcher-state.json'
$backendScript = Join-Path $workspace 'backend/scripts/dev/flutter-e2e.mjs'
$worker = Join-Path $workspace 'backend/scripts/dev/run-flutter-e2e.ps1'
$preflight = Join-Path $workspace 'backend/scripts/dev/check-flutter-e2e.mjs'
$pgBin = 'C:\Program Files\PostgreSQL\17\bin'
$mutex = $null
$locked = $false
$state = @{ format = 1; workspace = $workspace; owned = @(); device = 'emulator-5554' }

function Say([string]$Message) { Write-Host $Message }
function Need([bool]$Condition, [string]$Message) { if (!$Condition) { throw $Message } }
function CommandPath([string]$Name) {
    $c = Get-Command $Name -ErrorAction SilentlyContinue
    Need ($null -ne $c) "Dependency missing: $Name. Nothing will be installed automatically."
    return $c.Source
}
function Listeners([int]$Port) {
    # This host sometimes reports a reachable listening socket as CLOSED. Do not
    # infer availability from the State enum; pair a TCP probe with owner lookup.
    $socket = New-Object System.Net.Sockets.TcpClient
    try {
        $pending = $socket.BeginConnect('127.0.0.1', $Port, $null, $null)
        if (!$pending.AsyncWaitHandle.WaitOne(1000)) { return @() }
        try { $socket.EndConnect($pending) } catch { return @() }
    } finally { $socket.Close() }
    $owners = @(Get-NetTCPConnection -ErrorAction Stop | Where-Object {
        $_.LocalPort -eq $Port -and $_.RemotePort -eq 0 -and $_.OwningProcess -gt 0 -and
        $_.LocalAddress -in @('127.0.0.1', '0.0.0.0', '::')
    })
    Need ($owners.Count -gt 0) "BLOCKED: port $Port responds but its owning process cannot be identified."
    return $owners
}
function ReadState {
    if (Test-Path -LiteralPath $stateFile) {
        $s = Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json
        Need ($s.format -eq 1 -and $s.workspace -eq $workspace) 'Launcher state belongs to another workspace.'
        $state.owned = @($s.owned)
    }
}
function SaveState {
    $temp = "$stateFile.$PID.tmp"
    $state | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $temp -Encoding UTF8
    Move-Item -LiteralPath $temp -Destination $stateFile -Force
}
function Record([string]$Kind, [int]$ProcessId, [string]$LogPrefix = '') {
    $p = Get-CimInstance Win32_Process -Filter "ProcessId=$ProcessId"
    Need ($null -ne $p) "$Kind exited before its process identity could be recorded."
    $entry = [pscustomobject]@{ kind=$Kind; id=$ProcessId; created=$p.CreationDate.ToUniversalTime().ToString('o'); executable=$p.ExecutablePath; logPrefix=$LogPrefix }
    $state.owned = @($state.owned) + @($entry)
    SaveState
}
function IsSame($Entry) {
    $p = Get-CimInstance Win32_Process -Filter "ProcessId=$($Entry.id)" -ErrorAction SilentlyContinue
    return ($null -ne $p -and $p.CreationDate.ToUniversalTime().ToString('o') -eq $Entry.created -and $p.ExecutablePath -eq $Entry.executable)
}
function VerifyDatabase([string]$Mode) {
    $result = & $node $preflight $Mode $pgBin 2>&1
    Need ($LASTEXITCODE -eq 0) "BLOCKED: E2E identity verification ($Mode). No further service will be started."
    $info = ($result | Out-String) | ConvertFrom-Json
    Say "PostgreSQL identity READY: $($info.database):$($info.port), system_identifier=$($info.systemIdentifier)"
}
function VerifyBackend {
    $ls = @(Listeners 3302)
    Need ($ls.Count -gt 0) 'Backend 3302 is not listening.'
    $ids = @($ls | Select-Object -ExpandProperty OwningProcess -Unique)
    Need ($ids.Count -eq 1) 'BLOCKED: ambiguous backend listener.'
    $p = Get-CimInstance Win32_Process -Filter "ProcessId=$($ids[0])"
    Need ($null -ne $p -and $p.ExecutablePath -eq $node -and $p.CommandLine.Contains($backendScript) -and $p.CommandLine.Contains('--execute-flutter-e2e')) 'BLOCKED: port 3302 is owned by an unverified process. It will not be stopped or reused.'
    foreach ($route in @('health','ready','dev/target')) {
        $r = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:3302/$route" -TimeoutSec 8 -MaximumRedirection 0
        Need ($r.StatusCode -eq 200) "Backend /$route did not return HTTP 200."
        $body = $r.Content | ConvertFrom-Json
        if ($route -eq 'health') { Need ($body.status -eq 'ok') 'Unexpected health response.' }
        if ($route -eq 'ready') { Need ($body.status -eq 'ready') 'Unexpected ready response.' }
        if ($route -eq 'dev/target') {
            Need ($body.mode -eq 'flutter-e2e' -and $body.database -eq 'axiora_flutter_e2e' -and $body.databasePort -eq 55440 -and $body.httpPort -eq 3302 -and $body.PSObject.Properties.Name -notcontains 'fixture') 'BLOCKED: incorrect backend database identity.'
        }
    }
    # /ready checks both guarded app/auth pools; /dev/target checks physical operator identity.
    Say "Backend READY: PID $($ids[0]); /health, /ready, /dev/target HTTP 200; guarded E2E pools verified."
}
function ConnectAndroidBackend([string]$Device) {
    & $adb -s $Device reverse tcp:3302 tcp:3302
    Need ($LASTEXITCODE -eq 0) 'adb reverse failed.'
    $reverse = & $adb -s $Device reverse --list | Out-String
    Need ($LASTEXITCODE -eq 0 -and $reverse -match '(?m)\btcp:3302\s+tcp:3302\s*$') 'adb reverse mapping could not be verified.'
    Say "Android READY: $Device; adb reverse tcp:3302 verified."
}
function Spawn([string]$Kind, [string]$Exe, [string]$Arguments, [string]$Directory) {
    $prefix = Join-Path $logDir $Kind
    $p = Start-Process -FilePath $Exe -ArgumentList $Arguments -WorkingDirectory $Directory -WindowStyle Hidden -RedirectStandardOutput "$prefix.out.log" -RedirectStandardError "$prefix.err.log" -PassThru
    Record $Kind $p.Id $prefix
    return $p
}
function RememberDescendants([string]$Kind) {
    foreach ($entry in @($state.owned | Where-Object { $_.kind -eq $Kind -and (IsSame $_) })) {
        $all = @(Get-CimInstance Win32_Process)
        $parents = @([int]$entry.id)
        while ($parents.Count -gt 0) {
            $children = @($all | Where-Object { $parents -contains [int]$_.ParentProcessId -and $_.CreationDate.ToUniversalTime() -ge ([datetime]$entry.created).ToUniversalTime() })
            $parents = @($children | Select-Object -ExpandProperty ProcessId)
            foreach ($child in $children) {
                if (@($state.owned | Where-Object { $_.id -eq $child.ProcessId -and (IsSame $_) }).Count -eq 0) {
                    Record ($Kind + '-child') $child.ProcessId
                }
            }
        }
    }
}
function StopOwned {
    $reverseOwned = @($state.owned | Where-Object kind -ne 'postgres')
    [array]::Reverse($reverseOwned)
    foreach ($entry in $reverseOwned) {
        if (!(IsSame $entry)) { continue }
        # Snapshot only descendants of this exact, still-live launcher child.
        $all = @(Get-CimInstance Win32_Process)
        $tree = @($entry)
        $parents = @([int]$entry.id)
        while ($parents.Count -gt 0) {
            $children = @($all | Where-Object { $parents -contains [int]$_.ParentProcessId -and $_.CreationDate.ToUniversalTime() -ge ([datetime]$entry.created).ToUniversalTime() })
            $parents = @($children | Select-Object -ExpandProperty ProcessId)
            foreach ($child in $children) {
                $tree += [pscustomobject]@{ id=$child.ProcessId; created=$child.CreationDate.ToUniversalTime().ToString('o'); executable=$child.ExecutablePath }
            }
        }
        [array]::Reverse($tree)
        foreach ($item in $tree) { if (IsSame $item) { Stop-Process -Id $item.id -ErrorAction Stop } }
        Say "Stopped launcher-owned $($entry.kind)."
    }
    foreach ($entry in @($state.owned | Where-Object kind -eq 'postgres')) {
        if (!(IsSame $entry)) { continue }
        VerifyDatabase '--database'
        $pgPid = [int](Get-Content -LiteralPath (Join-Path $cluster 'postmaster.pid') -TotalCount 1)
        Need ($pgPid -eq $entry.id) 'PostgreSQL ownership changed; refusing stop.'
        & (Join-Path $pgBin 'pg_ctl.exe') -D $cluster -m fast -w -t 60 stop
        Need ($LASTEXITCODE -eq 0) 'Could not stop launcher-owned PostgreSQL.'
    }
    $state.owned = @($state.owned | Where-Object { IsSame $_ })
    SaveState
    Say 'Owned processes stopped. Pre-existing processes and adb reverse mappings are preserved.'
}

try {
    Need (!($Check -and $Stop)) 'Choose either -Check or -Stop.'
    Need (!($RealDocumentsDevice -and ($Check -or $Stop))) 'Use -RealDocumentsDevice on its own.'
    $node = CommandPath 'node.exe'
    if ($RealDocumentsDevice) {
        $adb = CommandPath 'adb.exe'
        VerifyBackend
        $ocr = Invoke-RestMethod -Uri 'http://127.0.0.1:5050/api/documents/health' -TimeoutSec 5 -MaximumRedirection 0
        Need ($ocr.ok -eq $true -and $ocr.configured -eq $true -and $ocr.engine -eq 'cloudflare-vision' -and
            $ocr.real_documents_enabled -eq $true) 'Document AI must be ready in REAL DOCUMENTS mode.'
        ConnectAndroidBackend $RealDocumentsDevice
        return
    }
    foreach ($f in @('pg_ctl.exe','pg_controldata.exe','postgres.exe')) { Need (Test-Path -LiteralPath (Join-Path $pgBin $f)) "Dependency missing: PostgreSQL 17 $f" }
    ReadState
    if (!$Check) {
        $nameHash = [System.BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash([System.Text.Encoding]::UTF8.GetBytes($workspace))).Replace('-','')
        $mutex = New-Object System.Threading.Mutex($false, "Local\AxioraE2E-$nameHash")
        try { $locked = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $locked = $true }
        Need $locked 'Another AXIORA launcher is running. Wait for it to finish.'
        ReadState
    }
    if ($Stop) { StopOwned; return }
    $flutter = CommandPath 'flutter.bat'
    $adb = CommandPath 'adb.exe'
    $sdk = Split-Path (Split-Path $adb -Parent) -Parent
    $emulator = Join-Path $sdk 'emulator/emulator.exe'
    foreach ($path in @($emulator, (Join-Path $workspace 'backend/node_modules/typescript/bin/tsc'), (Join-Path $workspace '.dart_tool/package_config.json'), (Join-Path $local 'credentials.dpapi'))) {
        Need (Test-Path -LiteralPath $path) "Dependency missing: $path. Restore dependencies manually; no automatic installation."
    }
    VerifyDatabase '--files'
    $pgListeners = @(Listeners 55440)
    if ($pgListeners.Count -gt 0) { VerifyDatabase '--database' }
    $backendListeners = @(Listeners 3302)
    if ($backendListeners.Count -gt 0) { VerifyBackend }
    if ($Check) {
        # No adb/flutter invocation: adb devices can start a daemon, Flutter may change SDK caches.
        $emulators = @(Get-CimInstance Win32_Process | Where-Object { $_.Name -match '^(emulator|qemu-system-.*)\.exe$' })
        Say "CHECK read-only: PostgreSQL listening=$($pgListeners.Count -gt 0); backend listening=$($backendListeners.Count -gt 0); emulator processes=$($emulators.Count)."
        Say 'Android boot, adb reverse and Flutter display are checked only during a real launch.'
        Say 'OPTIONAL GATED: Fastify Admin/AI replacements are available for validation; credentials and live SQL workflow are not verified. See AXIORA_FIREBASE_REMOVAL_PROGRESS.md. No optional service is started.'
        return
    }
    $logDir = Join-Path $local ('launcher-logs/' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8))
    New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    Say "Logs: $logDir"
    if ($pgListeners.Count -eq 0) {
        & (Join-Path $pgBin 'pg_ctl.exe') -D $cluster -l (Join-Path $logDir 'postgres.log') -w -t 60 start
        Need ($LASTEXITCODE -eq 0) 'Existing PostgreSQL E2E cluster could not start. See postgres.log.'
        Record 'postgres' ([int](Get-Content -LiteralPath (Join-Path $cluster 'postmaster.pid') -TotalCount 1))
    }
    VerifyDatabase '--database'
    if ($backendListeners.Count -eq 0) {
        Say 'Building existing backend (no provisioning or migrations)...'
        & $node (Join-Path $workspace 'backend/node_modules/typescript/bin/tsc') --project (Join-Path $workspace 'backend/tsconfig.json')
        Need ($LASTEXITCODE -eq 0) 'Backend TypeScript build failed.'
        $backend = Spawn 'backend' $node ('"' + $backendScript + '" --execute-flutter-e2e') (Join-Path $workspace 'backend')
        $deadline = (Get-Date).AddSeconds(45)
        while (@(Listeners 3302).Count -eq 0 -and (Get-Date) -lt $deadline) {
            Need (!( $backend.HasExited )) 'E2E backend exited. See backend.err.log (private errors suppressed).'
            Start-Sleep -Milliseconds 500
        }
    }
    VerifyBackend
    $devices = & $adb devices 2>&1 | Out-String
    Need ($LASTEXITCODE -eq 0) 'adb devices failed.'
    if ($devices -notmatch '(?m)^emulator-5554\s+device\s*$') {
        $existing = @(Get-CimInstance Win32_Process | Where-Object { $_.Name -match '^(emulator|qemu-system-.*)\.exe$' })
        if ($devices -notmatch '(?m)^emulator-5554\s+' -and $existing.Count -eq 0) {
            $avds = @(& $emulator -list-avds | Where-Object { $_.Trim() })
            Need ($LASTEXITCODE -eq 0 -and $avds.Count -eq 1) 'BLOCKED: expected one existing AVD; refusing to create or guess an AVD.'
            $avd = $avds[0].Trim()
            Need ($avd -match '^[A-Za-z0-9_.-]+$') 'Unsafe AVD name.'
            $null = Spawn 'emulator' $emulator ("-avd $avd -port 5554 -no-boot-anim") $workspace
        } else { Say 'Reusing existing Android emulator; waiting for emulator-5554.' }
    }
    $deadline = (Get-Date).AddSeconds(240)
    do {
        $ErrorActionPreference = 'Continue' # Offline/booting adb emits expected native stderr.
        try { $boot = (& $adb -s emulator-5554 shell getprop sys.boot_completed 2>$null | Out-String).Trim() }
        finally { $ErrorActionPreference = 'Stop' }
        if ($boot -eq '1') { break }
        Need ((Get-Date) -lt $deadline) 'BLOCKED: Android emulator did not finish booting within 240s.'
        Start-Sleep -Seconds 3
    } while ($true)
    RememberDescendants 'emulator'
    ConnectAndroidBackend 'emulator-5554'
    $runs = @(Get-CimInstance Win32_Process | Where-Object { $_.Name -match '^dart(vm)?\.exe$' -and $_.CommandLine -match 'flutter_tools.snapshot.*\brun\b' })
    $ownedFlutter = @($state.owned | Where-Object { $_.kind -eq 'flutter' -and (IsSame $_) })
    if ($runs.Count -gt 0 -or $ownedFlutter.Count -gt 0) {
        Need ($ownedFlutter.Count -eq 1) 'BLOCKED: an unowned Flutter run is active; refusing a duplicate or unverified reuse.'
        Say 'Flutter E2E already running under this launcher; reused.'
    } else {
        $flutterProcess = Spawn 'flutter' 'powershell.exe' ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $worker + '" -Project "' + $workspace + '" -Flutter "' + $flutter + '"') $workspace
        Say 'Building/starting Flutter E2E. Progress: flutter.out.log (up to 10 minutes).'
        $deadline = (Get-Date).AddMinutes(10)
        $nextProgress = (Get-Date).AddSeconds(30)
        do {
            Need (!$flutterProcess.HasExited) 'Flutter exited before startup completed. See flutter.out.log and flutter.err.log.'
            $output = Get-Content -LiteralPath (Join-Path $logDir 'flutter.out.log') -Raw -ErrorAction SilentlyContinue
            if ($null -eq $output) { $output = '' }
            Need ($output -notmatch 'RenderFlex overflowed|No Overlay widget found|EXCEPTION CAUGHT BY WIDGETS') 'Flutter reported a startup UI exception. See flutter.out.log.'
            if ($output -match 'A Dart VM Service|Flutter run key commands') {
                $appPid = & $adb -s emulator-5554 shell pidof com.example.smart_constat
                if ($LASTEXITCODE -eq 0 -and $appPid) { break }
            }
            Need ((Get-Date) -lt $deadline) 'Flutter startup timed out. Processes are preserved; inspect flutter.out.log.'
            if ((Get-Date) -ge $nextProgress) {
                Say 'Waiting for Flutter build and Android application startup...'
                $nextProgress = (Get-Date).AddSeconds(30)
            }
            Start-Sleep -Seconds 3
        } while ($true)
        Say 'Flutter READY: application process and debug session verified on emulator-5554.'
    }
    RememberDescendants 'flutter'
    Say 'OPTIONAL GATED: Admin/AI cutover requires validated SQL and service credentials. See AXIORA_FIREBASE_REMOVAL_PROGRESS.md.'
    Say 'Services remain available. Stop only launcher-owned processes: .\run-axiora.ps1 -Stop'
} catch {
    # No environment, command output or credentials are included in error reports.
    Write-Host ('BLOCKED: ' + $_.Exception.Message) -ForegroundColor Red
    throw 'AXIORA startup/check stopped. See the safe diagnostic above. PowerShell remains open.'
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    if ($null -ne $mutex) { $mutex.Dispose() }
}
