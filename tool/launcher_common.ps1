function Read-EnvironmentFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Configuration file missing: $Path"
    }
    $values = @{}
    foreach ($raw in [IO.File]::ReadAllLines($Path)) {
        $line = $raw.Trim()
        if (-not $line -or $line.StartsWith('#')) { continue }
        if ($line.StartsWith('export ')) { $line = $line.Substring(7).TrimStart() }
        $separator = $line.IndexOf('=')
        if ($separator -lt 1) { continue }
        $key = $line.Substring(0, $separator).Trim()
        $value = $line.Substring($separator + 1).Trim()
        if ($key -notmatch '^[A-Za-z_][A-Za-z0-9_]*$') { continue }
        if ($value.Length -ge 2 -and (
            ($value.StartsWith('"') -and $value.EndsWith('"')) -or
            ($value.StartsWith("'") -and $value.EndsWith("'")))) {
            $value = $value.Substring(1, $value.Length - 2)
        }
        $values[$key] = $value
    }
    return $values
}

function Require-File([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Required file missing: $Path"
    }
    return $Path
}

function Find-Executable([string]$Name, [string]$Fallback = '') {
    $command = Get-Command $Name -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { return $command.Source }
    if ($Fallback -and (Test-Path -LiteralPath $Fallback -PathType Leaf)) { return $Fallback }
    throw "Cannot find $Name. Install it or add it to PATH, then run the launcher again."
}

function Get-ServicePort([hashtable]$Values, [string]$Key, [int]$Default) {
    if (-not $Values.ContainsKey($Key)) { return $Default }
    $portNumber = 0
    if (-not [int]::TryParse($Values[$Key], [ref]$portNumber) -or
        $portNumber -lt 1024 -or $portNumber -gt 65535) {
        throw "Invalid $Key in the backend .env."
    }
    return $portNumber
}

function Check-MobileEndpoint([hashtable]$Values, [string]$Key, [int]$Port) {
    $endpoint = $null
    if (-not [Uri]::TryCreate([string]$Values[$Key], [UriKind]::Absolute, [ref]$endpoint) -or
        $endpoint.Scheme -ne 'http' -or $endpoint.Host -ne '10.0.2.2' -or
        $endpoint.Port -ne $Port -or $endpoint.AbsolutePath -ne '/' -or
        $endpoint.Query -or $endpoint.Fragment -or $endpoint.UserInfo) {
        throw "Set $Key=http://10.0.2.2:$Port in $mobileRoot\.env for the Android emulator."
    }
}

function Get-Listener([int]$Port) {
    return Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue |
        Select-Object -First 1
}

function Test-LocalTcpPort(
    [int]$Port,
    [string]$HostName = '127.0.0.1',
    [int]$TimeoutMilliseconds = 1000
) {
    $client = New-Object System.Net.Sockets.TcpClient
    $async = $null
    try {
        $async = $client.BeginConnect($HostName, $Port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMilliseconds, $false)) {
            throw "Timed out after $TimeoutMilliseconds ms."
        }
        $client.EndConnect($async)
        if (-not $client.Connected) { throw 'Connection did not reach the connected state.' }
        return $true
    } catch {
        throw "TCP probe failed for ${HostName}:$Port. $($_.Exception.Message)"
    } finally {
        if ($async -and $async.AsyncWaitHandle) { $async.AsyncWaitHandle.Close() }
        $client.Close()
    }
}
function Test-ServiceHealth([string]$Url, [string]$Service = '') {
    try {
        if ($Service) {
            $body = Invoke-RestMethod -Uri $Url -TimeoutSec 3
            return $body.service -eq $Service
        }
        $response = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 3
        return $response.StatusCode -eq 200 -and $response.Content -match '<app-root'
    } catch { return $false }
}

function Wait-Service([string]$Name, [string]$Url, [string]$Service, [int]$Seconds = 120) {
    $deadline = [DateTime]::UtcNow.AddSeconds($Seconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (Test-ServiceHealth $Url $Service) { return }
        Start-Sleep -Seconds 1
    }
    throw "$Name did not become ready at $Url. Check its logs in $logRoot."
}

function Quote-ProcessArgument([string]$Value) {
    if ($Value -match '["\r\n]') { throw 'Unsupported quote or newline in a launch argument.' }
    # Native Windows process arguments, never evaluated as shell commands.
    return '"' + $Value.TrimEnd('\') + ('\' * ($Value.Length - $Value.TrimEnd('\').Length) * 2) + '"'
}

function Start-BackgroundService(
    [string]$Name, [string]$Executable, [string[]]$Arguments,
    [string]$WorkingDirectory, [hashtable]$EnvironmentValues
) {
    $previous = @{}
    try {
        foreach ($key in $EnvironmentValues.Keys) {
            $previous[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
            [Environment]::SetEnvironmentVariable($key, $EnvironmentValues[$key], 'Process')
        }
        $argumentLine = ($Arguments | ForEach-Object { Quote-ProcessArgument $_ }) -join ' '
        $started = Start-Process -FilePath $Executable -ArgumentList $argumentLine `
            -WorkingDirectory $WorkingDirectory -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput (Join-Path $logRoot "$Name.stdout.log") `
            -RedirectStandardError (Join-Path $logRoot "$Name.stderr.log")
        Write-Host "Started $Name (PID $($started.Id))." -ForegroundColor Green
    } finally {
        foreach ($key in $previous.Keys) {
            [Environment]::SetEnvironmentVariable($key, $previous[$key], 'Process')
        }
    }
}

function Ensure-Service(
    [string]$Name, [int]$Port, [string]$HealthPath, [string]$Service,
    [string]$Executable, [string[]]$Arguments, [string]$WorkingDirectory,
    [hashtable]$EnvironmentValues, [string[]]$ConfigurationFiles,
    [string]$OwnershipMarker, [string]$RequiredArguments = ''
) {
    $url = "http://127.0.0.1:$Port$HealthPath"
    $listener = Get-Listener $Port
    if ($listener) {
        $owner = Get-CimInstance Win32_Process -Filter "ProcessId=$($listener.OwningProcess)"
        $owned = $owner -and $owner.CommandLine -and
            $owner.CommandLine.IndexOf($OwnershipMarker, [StringComparison]::OrdinalIgnoreCase) -ge 0
        if (-not $owned) {
            throw "Port $Port is occupied by a process this launcher cannot identify as $Name. Nothing was stopped."
        }
        $reload = [bool]$RestartBackends -and $Name -ne 'admin'
        foreach ($configurationFile in $ConfigurationFiles) {
            if ((Get-Item -LiteralPath $configurationFile).LastWriteTimeUtc -gt $owner.CreationDate.ToUniversalTime()) {
                $reload = $true
            }
        }
        if ($RequiredArguments -and $owner.CommandLine -notmatch $RequiredArguments) { $reload = $true }
        if (-not $reload -and (Test-ServiceHealth $url $Service)) {
            Write-Host "$Name is already running on port $Port." -ForegroundColor Green
            return
        }
        Write-Host "Restarting $Name to load its saved configuration."
        Stop-Process -Id $owner.ProcessId -ErrorAction Stop
        $deadline = [DateTime]::UtcNow.AddSeconds(15)
        while ((Get-Listener $Port) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 300 }
        if (Get-Listener $Port) { throw "$Name has not released port $Port." }
    }
    Start-BackgroundService $Name $Executable $Arguments $WorkingDirectory $EnvironmentValues
    Wait-Service $Name $url $Service
}

function Get-AndroidDevices([string]$Adb) {
    $listing = & $Adb devices 2>$null
    foreach ($line in $listing) {
        if ($line -match '^(\S+)\s+device$') { $Matches[1] }
    }
}

function Get-LocalHttpStatus([string]$Url, [string]$Method = 'GET', [string]$Body = '') {
    try {
        $parameters = @{ Uri = $Url; Method = $Method; UseBasicParsing = $true; TimeoutSec = 3 }
        if ($Body) { $parameters['Body'] = $Body; $parameters['ContentType'] = 'application/json' }
        return [int](Invoke-WebRequest @parameters).StatusCode
    } catch {
        if ($_.Exception.Response) { return [int]$_.Exception.Response.StatusCode }
        return 0
    }
}

function Wait-QAEmulators([string]$ProjectId = 'demo-axiora-01', [int]$TimeoutSeconds = 240, [string]$StopFile = '') {
    if ($ProjectId -ne 'demo-axiora-01') { throw 'Only the local QA namespace is permitted.' }
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    $exports = @('registerUser', 'adminDecision', 'approveInsuranceChange', 'rejectInsuranceChange', 'uploadConstatEvidence', 'readConstatEvidence')
    $lastFailure = 'No Firebase readiness response was received.'
    do {
        if ($StopFile -and (Test-Path -LiteralPath $StopFile)) { throw 'Startup cancelled by STOP_AXIORA_PFA.' }
        $complete = $false
        try {
            $hub = Invoke-RestMethod 'http://127.0.0.1:4400/emulators' -TimeoutSec 3
            $complete = $true
            foreach ($pair in @(@('auth',9099), @('firestore',8085), @('functions',5001), @('storage',9199))) {
                $emulator = [string]$pair[0]
                $port = [int]$pair[1]
                if (-not $hub.$emulator) {
                    $lastFailure = "Emulator Hub did not report $emulator."
                    $complete = $false
                    break
                }
                if ([int]$hub.$emulator.port -ne $port) {
                    $lastFailure = "Emulator Hub reported $emulator on port $($hub.$emulator.port); expected $port."
                    $complete = $false
                    break
                }
                try { $null = Test-LocalTcpPort -HostName '127.0.0.1' -Port $port -TimeoutMilliseconds 1000 }
                catch {
                    $lastFailure = $_.Exception.Message
                    $complete = $false
                    break
                }
            }
            if ($complete) {
                foreach ($name in $exports) {
                    $status = Get-LocalHttpStatus "http://127.0.0.1:5001/$ProjectId/us-central1/$name" 'POST' '{"data":{}}'
                    if ($status -ne 401) {
                        $lastFailure = "Function export $name returned HTTP $status; expected 401."
                        $complete = $false; break
                    }
                }
            }
        } catch {
            $lastFailure = $_.Exception.Message
            $complete = $false
        }
        if ($complete) { Write-Host 'All four Firebase QA emulators and six callable exports are ready.'; return }
        Start-Sleep -Seconds 2
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Firebase QA readiness timed out; inspect firebase.log (hub, ports and Functions exports must all be ready). Last check: $lastFailure"
}

