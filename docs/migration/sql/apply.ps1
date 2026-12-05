# Controlled forward-only runner. Passwords are requested only by native psql -W.
[CmdletBinding()]
param(
    [switch]$ApplyToEmptyLocalDBAXIORA,
    [switch]$ApplyV006ToLocalDBAXIORA,
    [switch]$ApplyV007ToLocalDBAXIORA,
    [switch]$VerifyV007LocalDBAXIORA,
    [switch]$PrepareOnly
)
$ErrorActionPreference = 'Stop'
$modeCount = @($ApplyToEmptyLocalDBAXIORA, $ApplyV006ToLocalDBAXIORA,
    $ApplyV007ToLocalDBAXIORA, $VerifyV007LocalDBAXIORA).Where({ $_ }).Count
if ($modeCount -ne 1) { throw 'Choose exactly one explicit migration/verification mode (also with -PrepareOnly).' }
$manifest = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'manifest.json') -Raw | ConvertFrom-Json
$expectedFiles = @('V001__identity_profiles.sql','V002__constats_forms_evidence.sql',
    'V003__auth_audit_delivery.sql','V004__invariants_permissions.sql',
    'V005__reference_indexes_triggers.sql','V006__auth_registration_acl.sql','V007__users_business_acl.sql')
if ($manifest.Count -ne 7 -or ($manifest.version -join ',') -ne '1,2,3,4,5,6,7') {
    throw 'Expected exactly versions 1 through 7, in order.'
}
if ($PSScriptRoot.Contains("'")) { throw 'Unsupported quote in script path.' }
foreach ($entry in $manifest) {
    if ($entry.filename -cne $expectedFiles[[int]$entry.version - 1] -or $entry.sha256 -cnotmatch '^[a-f0-9]{64}$') {
        throw 'Unsafe manifest entry.'
    }
    $hash = (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot $entry.filename) -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($hash -cne $entry.sha256) { throw "Migration checksum differs: $($entry.filename)" }
}
$base = $PSScriptRoot.Replace('\','/')
$driver = [System.Collections.Generic.List[string]]::new()
$driver.Add('\set ON_ERROR_STOP on')
if ($VerifyV007LocalDBAXIORA) { $driver.Add('BEGIN READ ONLY;') } else { $driver.Add('BEGIN;') }
$driver.Add("SET LOCAL lock_timeout = '5s';")
$driver.Add("SET LOCAL statement_timeout = '60s';")
if (-not $VerifyV007LocalDBAXIORA) { $driver.Add('SELECT pg_advisory_xact_lock(170011, 5432);') }
$driver.Add("\ir '$base/guard.sql'")
function Add-HistoryCheck([int]$Count) {
    $driver.Add(('DO $$ BEGIN IF (SELECT count(*) FROM axiora.schema_migrations) <> {0} THEN RAISE EXCEPTION ''Unexpected installed migration count; stop without replay''; END IF; END $$;' -f $Count))
    foreach ($entry in ($manifest | Where-Object { $_.version -le $Count })) {
        $driver.Add(('DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM axiora.schema_migrations WHERE version = {0} AND filename = ''{1}'' AND sha256 = ''{2}'') THEN RAISE EXCEPTION ''Migration checksum/history mismatch''; END IF; END $$;' -f [int]$entry.version,$entry.filename,$entry.sha256))
    }
}
function Add-Migration([int]$Version) {
    $entry = $manifest[$Version - 1]
    $driver.Add("\ir '$base/$($entry.filename)'")
    $driver.Add(('INSERT INTO axiora.schema_migrations(version,filename,sha256) VALUES ({0},''{1}'',''{2}'');' -f $Version,$entry.filename,$entry.sha256))
}
if ($VerifyV007LocalDBAXIORA) {
    Add-HistoryCheck 7
    $driver.Add("\ir '$base/assert_v006.sql'")
    $driver.Add("\ir '$base/assert_v007.sql'")
} elseif ($ApplyV007ToLocalDBAXIORA) {
    # No bootstrap/fallback and no includes of V001-V006 in this branch.
    Add-HistoryCheck 6
    $driver.Add("\ir '$base/assert_v006.sql'")
    Add-Migration 7
    $driver.Add("\ir '$base/assert_v007.sql'")
} elseif ($ApplyV006ToLocalDBAXIORA) {
    Add-HistoryCheck 5
    Add-Migration 6
    $driver.Add("\ir '$base/assert_v006.sql'")
} else {
    $driver.Add(@'
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname <> 'information_schema')
 OR EXISTS (SELECT 1 FROM pg_namespace WHERE nspname NOT LIKE 'pg_%' AND nspname NOT IN ('public','information_schema'))
 OR EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname <> 'information_schema')
 OR EXISTS (SELECT 1 FROM pg_extension WHERE extname <> 'plpgsql') THEN
  RAISE EXCEPTION 'Expected empty database; stop without changing existing objects';
 END IF;
END $$;
'@)
    foreach ($entry in $manifest) { Add-Migration ([int]$entry.version) }
    $driver.Add("\ir '$base/assert_v006.sql'")
    $driver.Add("\ir '$base/assert_v007.sql'")
}
$driver.Add('SET CONSTRAINTS ALL IMMEDIATE;')
$driver.Add('COMMIT;')
$driver.Add('\echo DBAXIORA migrations verified.')
$driverFile = Join-Path ([System.IO.Path]::GetTempPath()) ('axiora-driver-' + [guid]::NewGuid().ToString('N') + '.psql')
[System.IO.File]::WriteAllText($driverFile,($driver -join [Environment]::NewLine),[System.Text.UTF8Encoding]::new($false))
if ($PrepareOnly) { Write-Output $driverFile; return }
$psql = 'C:\Program Files\PostgreSQL\17\bin\psql.exe'
if (-not (Test-Path -LiteralPath $psql)) { throw 'psql 17 unavailable at the reviewed path.' }
$env:PGPASSWORD = $null
$env:PGSERVICE = $null
$env:PGSERVICEFILE = $null
$env:PGPASSFILE = 'NUL'
$env:PGHOSTADDR = '127.0.0.1'
$env:PGCLIENTENCODING = 'UTF8'
$env:PGCONNECT_TIMEOUT = '5'
$env:PGOPTIONS = $null
$env:PGSSLMODE = 'prefer'
& $psql -X -W -h 127.0.0.1 -p 5432 -U axiora_owner -d DBAXIORA -v ON_ERROR_STOP=1 -f $driverFile
if ($LASTEXITCODE -ne 0) { throw 'Migration/verification failed. No automatic retry/repair/reset; transaction not committed.' }
