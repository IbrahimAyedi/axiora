# PowerShell 5.1. Execute ONLY after explicit operator approval.
# Exactly one persistent synthetic user and one session; no cleanup/deletion.
[CmdletBinding()]
param([switch]$Approved)
$ErrorActionPreference = 'Stop'
if (-not $Approved) { throw 'Explicit operator approval required; no requests performed.' }

Add-Type -AssemblyName System.Net.Http
$handler = New-Object System.Net.Http.HttpClientHandler
$handler.UseProxy = $false
$handler.AllowAutoRedirect = $false
$http = New-Object System.Net.Http.HttpClient($handler)
$http.BaseAddress = [Uri]'http://127.0.0.1:3000'
$http.Timeout = [TimeSpan]::FromSeconds(30)

function Call-LocalAuth([string]$Method, [string]$Path, $Body, [string]$Token, [int]$Expected) {
    $request = New-Object System.Net.Http.HttpRequestMessage
    $request.Method = New-Object System.Net.Http.HttpMethod($Method)
    $request.RequestUri = [Uri]::new($http.BaseAddress, $Path)
    $response = $null
    try {
        if ($Body) {
            $json = ConvertTo-Json -InputObject $Body -Compress
            $request.Content = New-Object System.Net.Http.StringContent($json, [Text.Encoding]::UTF8, 'application/json')
        }
        if ($Token) {
            $request.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $Token)
        }
        $response = $http.SendAsync($request).GetAwaiter().GetResult()
        if ([int]$response.StatusCode -ne $Expected) {
            throw "Unexpected HTTP status for $Path; stopped without displaying response."
        }
        $raw = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        if ($raw) { return ConvertFrom-Json -InputObject $raw }
    } catch {
        throw "Check failed for $Path; response and secrets suppressed. Do not rerun registration blindly."
    } finally {
        if ($response) { $response.Dispose() }
        $request.Dispose()
    }
}

function Get-TokenHash([string]$Value) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Value)))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $null = Call-LocalAuth 'GET' '/health' $null '' 200
    $null = Call-LocalAuth 'GET' '/ready' $null '' 200
    $null = Call-LocalAuth 'GET' '/auth/me' $null '' 401
    $email = 'synthetic-task5b1-' + [Guid]::NewGuid().ToString('N') + '@example.invalid'
    $bytes = New-Object byte[] 32
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    $password = [Convert]::ToBase64String($bytes)

    # Privilege fields must be rejected before account creation.
    $null = Call-LocalAuth 'POST' '/auth/register' @{
        email=$email; password=$password; role='admin'; isAdmin=$true
    } '' 400
    $registration = Call-LocalAuth 'POST' '/auth/register' @{email=$email; password=$password} '' 202
    if ($registration.message -ne 'Registration request received' -or $registration.token -or $registration.user) {
        throw 'Registration acknowledgement invariant failed.'
    }
    $login = Call-LocalAuth 'POST' '/auth/login' @{email=$email; password=$password} '' 200
    if ($login.user.role -ne 'user' -or -not $login.token -or -not $login.user.uid) {
        throw 'Login invariant failed.'
    }
    $me = Call-LocalAuth 'GET' '/auth/me' $null $login.token 200
    if ($me.user.uid -ne $login.user.uid -or $me.user.role -ne 'user') { throw 'Identity invariant failed.' }
    $null = Call-LocalAuth 'POST' '/auth/logout' $null $login.token 204
    $null = Call-LocalAuth 'GET' '/auth/me' $null $login.token 401
    # Only UID and SHA-256 hashes reach this read-only helper through stdin.
    $audit = @{
        uid=$login.user.uid
        hashes=@((Get-TokenHash $login.token))
    } | ConvertTo-Json -Compress
    $audit | node (Join-Path $PSScriptRoot 'verify-local-auth-db.mjs')
    if ($LASTEXITCODE -ne 0) { throw 'Database consistency check failed.' }
    Write-Output 'PASS: one synthetic ordinary user; login/me/logout/revocation and DB consistency verified.'
    Write-Output 'Persistent user and one revoked session retained. No cleanup performed.'
} finally {
    $password = $null; $bytes = $null; $registration = $null; $login = $null
    $audit = $null; $me = $null
    $http.Dispose(); $handler.Dispose()
    Pop-Location
}
