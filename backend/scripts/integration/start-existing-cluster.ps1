<#
.SYNOPSIS
Start the existing PostgreSQL 55439 integration cluster only.

.DESCRIPTION
This script starts the existing integration cluster without any initialization,
migration, or restoration. It verifies the cluster identity before and after start.

SAFETY GUARANTEES:
- Never executes initdb, DROP, TRUNCATE, RESET, or restoration
- Verifies physical identity (data_directory and system_identifier)
- Verifies SQL identity (marker) after start
- Only operates on the approved disposable 55439 cluster
- Requires explicit operator approval flag

.PARAMETER Execute
Required explicit confirmation flag.

.EXAMPLE
.\start-existing-cluster.ps1 -Execute
#>

[CmdletBinding()]
param(
    [switch]$Execute
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'start-only-safety.ps1')

# ============================================================================
# CONFIGURATION
# ============================================================================

$Root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$Sandbox = Join-Path (Join-Path $Root '.local') 'constats-it'
$ManifestPath = Join-Path $Sandbox 'manifest.json'
$ClusterPath = Join-Path $Sandbox 'cluster'
$CredentialsPath = Join-Path $Sandbox 'credentials.dpapi'
$LogPath = Join-Path $Sandbox 'postgres.log'
$PgBin = 'C:\Program Files\PostgreSQL\17\bin'
$PgCtl = Join-Path $PgBin 'pg_ctl.exe'
$PgControlData = Join-Path $PgBin 'pg_controldata.exe'
$Psql = Join-Path $PgBin 'psql.exe'

$ExpectedTarget = @{
    host = '127.0.0.1'
    port = 55439
    database = 'axiora_constats_it'
}

# Purge inherited PostgreSQL environment
# Include PGHOSTADDR and future libpq variables: -h alone does not override PGHOSTADDR.
foreach ($entry in @(Get-ChildItem Env: | Where-Object { $_.Name -like 'PG*' })) {
    Remove-Item -LiteralPath ('Env:' + $entry.Name) -ErrorAction Stop
}

# ============================================================================
# PREFLIGHT CHECKS
# ============================================================================

function Write-Status {
    param([string]$Message, [string]$Level = 'INFO')
    $color = switch ($Level) {
        'ERROR' { 'Red' }
        'WARN' { 'Yellow' }
        'PASS' { 'Green' }
        default { 'Cyan' }
    }
    Write-Host "[$Level] $Message" -ForegroundColor $color
}

function Test-PortListening {
    param([string]$TargetHost, [int]$Port)
    $tcpClient = New-Object System.Net.Sockets.TcpClient
    try {
        $tcpClient.Connect($TargetHost, $Port)
        $tcpClient.Close()
        return $true
    } catch {
        return $false
    }
}

Write-Status "Starting existing PostgreSQL 55439 integration cluster"
Write-Status "Workspace: $Root"

# Verify Execute flag
if (-not $Execute) {
    Write-Status "This script requires -Execute flag for explicit confirmation" -Level ERROR
    Write-Status "Usage: .\start-existing-cluster.ps1 -Execute" -Level ERROR
    exit 1
}

# Verify PostgreSQL binaries
if (-not (Test-Path $Psql)) { throw 'psql 17 unavailable.' }
if (-not (Test-Path $CredentialsPath)) { throw 'Credentials file unavailable.' }
$null = Assert-PhysicalPath $CredentialsPath $CredentialsPath
$null = Assert-PhysicalPath $ManifestPath $ManifestPath
$null = Assert-PhysicalPath $Sandbox $Sandbox
if (Test-Path -LiteralPath $LogPath) { $null = Assert-PhysicalPath $LogPath $LogPath }
if (-not (Test-Path $PgCtl)) {
    Write-Status "PostgreSQL 17 not found at: $PgBin" -Level ERROR
    exit 1
}
if (-not (Test-Path $PgControlData)) {
    Write-Status "pg_controldata not found at: $PgControlData" -Level ERROR
    exit 1
}

# Verify manifest
if (-not (Test-Path $ManifestPath)) {
    Write-Status "Manifest not found: $ManifestPath" -Level ERROR
    Write-Status "Cluster was never provisioned" -Level ERROR
    exit 1
}

$Manifest = Get-Content $ManifestPath -Raw | ConvertFrom-Json

# Verify manifest structure
if ($Manifest.marker -cnotmatch '^[a-f0-9]{64}$') { throw 'Invalid cluster marker format.' }
if ($Manifest.format -ne 1) {
    Write-Status "Invalid manifest format: $($Manifest.format)" -Level ERROR
    exit 1
}

if ($Manifest.target.host -ne $ExpectedTarget.host -or 
    $Manifest.target.port -ne $ExpectedTarget.port -or
    $Manifest.target.database -ne $ExpectedTarget.database) {
    Write-Status "Manifest target mismatch" -Level ERROR
    Write-Status "Expected: $($ExpectedTarget.host):$($ExpectedTarget.port)/$($ExpectedTarget.database)" -Level ERROR
    Write-Status "Found: $($Manifest.target.host):$($Manifest.target.port)/$($Manifest.target.database)" -Level ERROR
    exit 1
}

Write-Status "Manifest target verified: $($ExpectedTarget.host):$($ExpectedTarget.port)/$($ExpectedTarget.database)" -Level PASS

# Reject all filesystem redirections, not merely lexical differences.
$ExpectedCluster = Assert-PhysicalPath -Path $Manifest.dataDirectory -AuthorizedPath $ClusterPath
# pg_wal / tablespace junctions could also redirect cluster writes.
Assert-ClusterTree $ExpectedCluster

Write-Status "Cluster directory verified: $ExpectedCluster" -Level PASS

# Verify marker file
$MarkerPath = Join-Path $ExpectedCluster 'AXIORA_IT_MARKER'
if (-not (Test-Path $MarkerPath)) {
    Write-Status "Cluster marker not found: $MarkerPath" -Level ERROR
    exit 1
}

$ActualMarker = (Get-Content $MarkerPath -Raw).Trim()
if ($ActualMarker -ne $Manifest.marker) {
    Write-Status "Cluster marker mismatch" -Level ERROR
    Write-Status "Expected: $($Manifest.marker)" -Level ERROR
    Write-Status "Found: $ActualMarker" -Level ERROR
    exit 1
}

Write-Status "Cluster marker verified" -Level PASS

# Verify PG_VERSION
$VersionPath = Join-Path $ExpectedCluster 'PG_VERSION'
if (-not (Test-Path $VersionPath)) {
    Write-Status "PG_VERSION not found: $VersionPath" -Level ERROR
    exit 1
}

$PgVersion = (Get-Content $VersionPath -Raw).Trim()
if ($PgVersion -ne '17') {
    Write-Status "PostgreSQL version mismatch: expected 17, found $PgVersion" -Level ERROR
    exit 1
}

Write-Status "PostgreSQL version verified: $PgVersion" -Level PASS

# Verify system_identifier BEFORE any start attempt
Write-Status "Verifying system_identifier before start..."
$ControlDataOutput = & $PgControlData $ExpectedCluster 2>&1

if ($LASTEXITCODE -ne 0) {
    Write-Status "pg_controldata failed to read cluster identity" -Level ERROR
    exit 1
}

$SystemIdentifierLine = $ControlDataOutput | Select-String -Pattern 'Database system identifier:\s+(\d+)'
if (-not $SystemIdentifierLine) {
    Write-Status "Could not extract system_identifier from pg_controldata" -Level ERROR
    exit 1
}

$PhysicalSystemId = $SystemIdentifierLine.Matches[0].Groups[1].Value

if ($PhysicalSystemId -cne $Manifest.systemIdentifier) {
    Write-Status "System identifier mismatch BEFORE start" -Level ERROR
    Write-Status "Expected: $($Manifest.systemIdentifier)" -Level ERROR
    Write-Status "Physical: $PhysicalSystemId" -Level ERROR
    exit 1
}

Assert-SystemIdentifier -Physical $PhysicalSystemId -Expected $Manifest.systemIdentifier
Write-Status "System identifier verified before start: $PhysicalSystemId" -Level PASS

# Check if already running
if (Test-PortListening -TargetHost $ExpectedTarget.host -Port $ExpectedTarget.port) {
    Write-Status "Port $($ExpectedTarget.port) is already listening" -Level WARN
    Write-Status "Verifying existing process identity..."
    
    # Verify it's our cluster
    $PidPath = Join-Path $ExpectedCluster 'postmaster.pid'
    if (-not (Test-Path $PidPath)) {
        Write-Status "Port is listening but no postmaster.pid found" -Level ERROR
        exit 1
    }
    
    Write-Status "Cluster appears to be already running" -Level PASS
    Write-Status "Proceeding to SQL identity verification..."
} else {
    Write-Status "Port $($ExpectedTarget.port) is available" -Level PASS
    
    # ========================================================================
    # START CLUSTER
    # ========================================================================
    
    Write-Status "Starting PostgreSQL cluster..."
    
    $StartArgs = @(
        '-D', $ExpectedCluster,
        '-l', $LogPath,
        '-o', "-h $($ExpectedTarget.host) -p $($ExpectedTarget.port) -c data_directory=`"$ExpectedCluster`"",
        '-w',
        'start'
    )
    
    # Recheck immediately before start; filesystem permissions must prevent concurrent
    # replacement by untrusted users (no script can close that OS-level race alone).
    $null = Assert-PhysicalPath $ExpectedCluster $ClusterPath
    & $PgCtl @StartArgs
    
    if ($LASTEXITCODE -ne 0) {
        Write-Status "pg_ctl start failed with exit code $LASTEXITCODE" -Level ERROR
        exit 1
    }
    
    Write-Status "pg_ctl start completed" -Level PASS
    
    # Wait for port to be available
    $maxWait = 30
    $waited = 0
    while (-not (Test-PortListening -TargetHost $ExpectedTarget.host -Port $ExpectedTarget.port) -and $waited -lt $maxWait) {
        Start-Sleep -Seconds 1
        $waited++
    }
    
    if (-not (Test-PortListening -TargetHost $ExpectedTarget.host -Port $ExpectedTarget.port)) {
        Write-Status "Cluster did not start listening on port $($ExpectedTarget.port) within $maxWait seconds" -Level ERROR
        exit 1
    }
    
    Write-Status "Cluster is listening on port $($ExpectedTarget.port)" -Level PASS
}

# ============================================================================
# SQL IDENTITY VERIFICATION
# ============================================================================

Write-Status "Verifying SQL identity..."

# Verify credentials file exists
if (-not (Test-Path $CredentialsPath)) {
    Write-Status "Credentials file not found: $CredentialsPath" -Level ERROR
    exit 1
}

# Decrypt in-process: no secret command-line argument or child stdout/stderr.
$Credentials = $null
$DecryptResult = $null
$SecureCredentials = $null
$CredentialPointer = [IntPtr]::Zero
try {
    try {
        $SecureCredentials = ConvertTo-SecureString (Get-Content -LiteralPath $CredentialsPath -Raw).Trim()
        $CredentialPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureCredentials)
        $DecryptResult = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($CredentialPointer)
        $Credentials = $DecryptResult | ConvertFrom-Json
        if (-not $Credentials.operator) { throw 'Missing operator credential.' }
    } catch { throw 'DPAPI credential access failed; private details suppressed.' }
    # Set PGPASSWORD environment variable for psql
    $env:PGPASSWORD = $Credentials.operator

    # Verify database identity
    $IdentityQuery = @"
SELECT 
    current_database() AS db,
    current_user AS role,
    host(inet_server_addr()) AS host,
    inet_server_port() AS port,
    current_setting('server_version_num')::int AS version,
    current_setting('session_replication_role') AS replication,
    current_setting('data_directory') AS directory,
    system_identifier::text AS system_id,
    (SELECT marker FROM axiora_it.identity) AS marker
FROM pg_control_system();
"@

    $SqlArgs = @(
        '-X', '-w', '-v', 'ON_ERROR_STOP=1',
        '-h', $ExpectedTarget.host,
        '-p', $ExpectedTarget.port,
        '-U', 'axiora_it_operator',
        '-d', $ExpectedTarget.database,
        '-t',
        '-A',
        '-F', '|',
        '-c', $IdentityQuery
    )

    $IdentityResult = & $Psql @SqlArgs 2>&1

    if ($LASTEXITCODE -ne 0) {
        Write-Status "SQL identity verification failed" -Level ERROR
        exit 1
    }

    $Fields = $IdentityResult -split '\|'
    Assert-SqlIdentity -Fields $Fields -Manifest $Manifest -Target $ExpectedTarget -ClusterPath $ClusterPath

    Write-Status "SQL identity verified successfully" -Level PASS
} finally {
    if ($CredentialPointer -ne [IntPtr]::Zero) {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($CredentialPointer)
    }
    if ($null -ne $SecureCredentials) { $SecureCredentials.Dispose() }
    if ($null -ne $Credentials) { $Credentials.operator = $null }
    $Credentials = $null
    $DecryptResult = $null
    # .NET strings cannot be reliably zeroized; release all references promptly.
    # Guarantee cleanup of sensitive environment variables
    if (Test-Path 'env:PGPASSWORD') {
        Remove-Item 'env:PGPASSWORD' -ErrorAction SilentlyContinue
    }
}

# ============================================================================
# SUCCESS
# ============================================================================

Write-Status ""
Write-Status "==============================================================" -Level PASS
Write-Status "PostgreSQL 55439 integration cluster is READY" -Level PASS
Write-Status "==============================================================" -Level PASS
Write-Status ""
Write-Status "Target: $($ExpectedTarget.host):$($ExpectedTarget.port)/$($ExpectedTarget.database)"
Write-Status "Data directory: $ExpectedCluster"
Write-Status "System identifier: $($Manifest.systemIdentifier)"
Write-Status "Marker: $($Manifest.marker.Substring(0, 16))..."
Write-Status "SQL identity: VERIFIED"
Write-Status ""
Write-Status "The cluster is ready for integration tests via execute-existing-local.mjs"
Write-Status ""

exit 0
