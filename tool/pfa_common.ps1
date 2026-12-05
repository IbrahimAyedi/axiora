Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$script:PfaRoot = Split-Path -Parent $PSScriptRoot
$script:PfaMobile = $script:PfaRoot
$script:PfaLogs = Join-Path $script:PfaRoot 'logs/pfa'
$script:PfaStatePath = Join-Path $script:PfaRoot '.axiora-pfa-runtime.json'
$script:PfaWorker = Join-Path $PSScriptRoot 'pfa_worker.ps1'
$script:PfaCancellation = ''
$script:PfaPorts = @(9099,5001,8085,9199,5050,5051,4202,4400,4500,9150,9299,9499)
. (Join-Path $PSScriptRoot 'launcher_common.ps1')

function Get-PfaProcess([int]$ProcessId) {
    Get-CimInstance Win32_Process -Filter "ProcessId=$ProcessId" -ErrorAction SilentlyContinue
}
function Get-PfaTree([int]$RootId) {
    $all = @(Get-CimInstance Win32_Process)
    $ids = @($RootId); $result = @()
    for ($cursor=0; $cursor -lt $ids.Count; $cursor++) {
        $current = $all | Where-Object ProcessId -eq $ids[$cursor] | Select-Object -First 1
        if ($current) {
            $result += $current
            $ids += @($all | Where-Object { $_.ParentProcessId -eq $current.ProcessId -and $_.CreationDate -ge $current.CreationDate } | Select-Object -ExpandProperty ProcessId)
        }
    }
    return $result
}
function Stop-PfaTree([int]$RootId, [switch]$KeepAndroidEmulator) {
    # Snapshot ancestry and creation times before stopping the wrapper. No name-wide kills.
    $tree = @(Get-PfaTree $RootId)
    if ($KeepAndroidEmulator) {
        $protected = @()
        foreach ($item in @($tree | Where-Object { $_.Name -eq 'emulator.exe' -or $_.Name -like 'qemu-system-*' })) {
            $protected += @(Get-PfaTree $item.ProcessId | Select-Object -ExpandProperty ProcessId)
        }
        $tree = @($tree | Where-Object { $_.ProcessId -notin $protected })
    }
    foreach ($item in $tree) {
        $current = Get-PfaProcess $item.ProcessId
        if ($current -and $current.CreationDate.ToUniversalTime().Ticks -eq $item.CreationDate.ToUniversalTime().Ticks) {
            Stop-Process -Id $current.ProcessId -Force -ErrorAction SilentlyContinue
        }
    }
}
function Read-PfaState {
    if (Test-Path -LiteralPath $script:PfaStatePath) {
        $state = Get-Content -LiteralPath $script:PfaStatePath -Raw | ConvertFrom-Json
        if ($state.root -ne $script:PfaRoot -or $state.project -ne 'demo-axiora-01') { throw 'Runtime state has an unexpected root/project; no processes will be stopped.' }
        return $state
    }
    return $null
}
function Write-PfaState($State) {
    $temp = $script:PfaStatePath + '.tmp'
    $State | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $temp -Encoding UTF8
    Move-Item -LiteralPath $temp -Destination $script:PfaStatePath -Force
}
function Test-PfaRecord($Record, [string]$RunId) {
    $p = Get-PfaProcess $Record.pid
    if (-not $p) { return $false }
    return $p.CreationDate.ToUniversalTime().ToString('o') -eq $Record.createdUtc -and
        $p.CommandLine.IndexOf($script:PfaWorker,[StringComparison]::OrdinalIgnoreCase) -ge 0 -and
        $p.CommandLine.Contains($RunId) -and $Record.workingDirectory.StartsWith($script:PfaRoot,[StringComparison]::OrdinalIgnoreCase)
}
function Get-PfaAdb {
    $sdk = $env:ANDROID_SDK_ROOT
    if (-not $sdk) { $sdk = $env:ANDROID_HOME }
    if (-not $sdk) { $sdk = Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
    return Find-Executable 'adb.exe' (Join-Path $sdk 'platform-tools/adb.exe')
}
function Restore-PfaMobileEnv([string]$RunId) {
    $backup = Join-Path $script:PfaMobile "build/pfa/$RunId-mobile.env"
    if (Test-Path -LiteralPath $backup) {
        [IO.File]::WriteAllBytes((Join-Path $script:PfaMobile '.env'), [IO.File]::ReadAllBytes($backup))
        Remove-Item -LiteralPath $backup -Force
    }
}
function Stop-PfaRun {
    $state = Read-PfaState
    if (-not $state) { Write-Host 'No RUN_AXIORA_PFA processes are recorded.'; return }
    Set-Content -LiteralPath (Join-Path $script:PfaLogs "$($state.runId).stop") -Value 'STOP' -Encoding ASCII
    foreach ($name in @('flutter','admin','damage','ocr','firebase')) {
        $record = @($state.services | Where-Object service -eq $name) | Select-Object -First 1
        if (-not $record) { continue }
        $valid = Test-PfaRecord $record $state.runId
        if ($name -eq 'flutter' -and $valid) {
            $marker = Join-Path $script:PfaLogs "$($state.runId)-android.json"
            if (Test-Path -LiteralPath $marker) {
                $android = Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json
                $adb = Get-PfaAdb
                $currentId = (& $adb -s $android.deviceId shell pidof com.example.smart_constat 2>$null | Out-String).Trim()
                if ($currentId -and $currentId -eq $android.appPid) { & $adb -s $android.deviceId shell am force-stop com.example.smart_constat 2>$null | Out-Null }
            }
        }
        if ($valid) { Stop-PfaTree $record.pid -KeepAndroidEmulator:($name -eq 'flutter'); Write-Host "Stopped $name." }
        elseif (Get-PfaProcess $record.pid) { Write-Warning "Skipped reused/unverified PID $($record.pid) for $name." }
    }
    Restore-PfaMobileEnv $state.runId
    $deadline = [DateTime]::UtcNow.AddSeconds(20)
    do {
        $occupied = @($script:PfaPorts | Where-Object { Get-Listener $_ })
        if (-not $occupied.Count) { break }
        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($occupied.Count) {
        throw "Ports remain occupied ($($occupied -join ', ')). Unrelated processes were not terminated; state retained for diagnosis."
    }
    Remove-Item -LiteralPath $script:PfaStatePath -Force
    Write-Host 'AXIORA PFA STOPPED; all expected service ports released. Android emulator left open.'
}

function Get-PfaLegacyRoot([int]$ProcessId) {
    $current = Get-PfaProcess $ProcessId
    if (-not $current) { return 0 }
    $chain = @($current)
    for ($i=0; $i -lt 7; $i++) {
        $parent = Get-PfaProcess $chain[-1].ParentProcessId
        if (-not $parent -or $parent.CreationDate -gt $chain[-1].CreationDate) { break }
        $chain += $parent
    }
    # Ownership requires an explicit working-copy service path, never just a port/name.
    $markers = @((Join-Path $script:PfaRoot 'damage_ai/app.py'), (Join-Path $script:PfaRoot 'document_ai/app.py'),
        (Join-Path $script:PfaMobile 'tool/start_qa_emulators.ps1'), $script:PfaWorker,
        (Join-Path $script:PfaRoot 'axiora-admin-main/axiora-admin-frontend/node_modules/@angular/cli/bin/ng.js'))
    $owned = @($chain | Where-Object {
        $line = $_.CommandLine
        $found = $false
        foreach ($marker in $markers) { if ($line -and $line.Replace('/','\').IndexOf($marker.Replace('/','\'),[StringComparison]::OrdinalIgnoreCase) -ge 0) { $found = $true } }
        $found
    })
    if ($owned.Count) { return [int]$owned[-1].ProcessId }
    return 0
}
function Clear-PfaStalePorts([switch]$InspectOnly) {
    $owned = @(); $unknown = @()
    foreach ($port in $script:PfaPorts) {
        $listener = Get-Listener $port
        if (-not $listener) { continue }
        $rootId = Get-PfaLegacyRoot $listener.OwningProcess
        if ($rootId) { $owned += $rootId }
        else {
            $p = Get-PfaProcess $listener.OwningProcess
            $unknown += "PORT $port OCCUPIED BY UNKNOWN PROCESS | PID $($listener.OwningProcess) | $($p.Name) | $($p.ExecutablePath)"
        }
    }
    # No partial cleanup before all ports have been classified.
    if ($unknown.Count) { throw ($unknown -join [Environment]::NewLine) }
    if ($InspectOnly) { return }
    foreach ($rootId in @($owned | Select-Object -Unique)) { Stop-PfaTree $rootId }
    $deadline = [DateTime]::UtcNow.AddSeconds(20)
    do {
        $occupied = @($script:PfaPorts | Where-Object { Get-Listener $_ })
        if (-not $occupied.Count) { return }
        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Owned stale service ports did not release: $($occupied -join ', ')"
}
function Start-PfaWorker($State, [string]$Service, [int[]]$Ports, [string]$Directory, [string]$DeviceId = '', [string]$AvdName = '', [string]$ImportPath = '', [string]$ExportManifest = '') {
    if (Test-Path -LiteralPath (Join-Path $script:PfaLogs "$($State.runId).stop")) { throw 'Startup cancelled by STOP_AXIORA_PFA.' }
    $ps = Find-Executable 'powershell.exe'
    $args = @('-NoProfile','-ExecutionPolicy','Bypass','-File',$script:PfaWorker,'-Service',$Service,'-RunId',$State.runId)
    if ($DeviceId) { $args += @('-DeviceId',$DeviceId) }
    if ($AvdName) { $args += @('-AvdName',$AvdName) }
    if ($ImportPath) { $args += @('-ImportPath',$ImportPath,'-ExportManifest',$ExportManifest) }
    $line = ($args | ForEach-Object { Quote-ProcessArgument $_ }) -join ' '
    $p = Start-Process -FilePath $ps -ArgumentList $line -WorkingDirectory $Directory -WindowStyle Hidden -PassThru
    $details = Get-PfaProcess $p.Id
    if (-not $details) { throw "$Service worker exited immediately; inspect $Service.log." }
    $State.services += [pscustomobject]@{service=$Service;pid=$p.Id;ports=$Ports;workingDirectory=$Directory;createdUtc=$details.CreationDate.ToUniversalTime().ToString('o')}
    Write-PfaState $State
    Write-Host "Starting $Service (tracked PID $($p.Id))..."
}
function Wait-PfaHealth([string]$Name,[string]$Url,[string]$Service,[int]$Seconds=180) {
    $deadline = [DateTime]::UtcNow.AddSeconds($Seconds)
    do {
        if ($script:PfaCancellation -and (Test-Path -LiteralPath $script:PfaCancellation)) { throw 'Startup cancelled by STOP_AXIORA_PFA.' }
        if ($script:PfaCancellation) {
            $run=[IO.Path]::GetFileNameWithoutExtension($script:PfaCancellation)
            if (Test-Path -LiteralPath (Join-Path $script:PfaLogs "$run-$Name.failed")) {throw "$Name worker failed; inspect logs/pfa/$Name.log."}
        }
        if (Test-ServiceHealth $Url $Service) { Write-Host "$Name is ready."; return }
        Start-Sleep -Seconds 2
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "$Name readiness timed out; inspect logs/pfa/$Name.log."
}
