# Explicit operator action only. Never invoked by the normal launcher.
param([Parameter(Mandatory=$true)][string]$CheckpointDirectory, [switch]$SelectVerified)
. (Join-Path $PSScriptRoot 'pfa_qa.ps1')
$lock=$null
try {
    New-Item -ItemType Directory -Path $script:PfaLogs -Force | Out-Null
    $lock=[IO.File]::Open((Join-Path $script:PfaLogs 'launcher.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    if (-not [IO.Path]::IsPathRooted($CheckpointDirectory)) {$CheckpointDirectory=Join-Path (Get-Location).Path $CheckpointDirectory}
    $directory=[IO.Path]::GetFullPath($CheckpointDirectory)
    $recovery=Join-Path $script:PfaRoot 'recovery-artifacts'
    if (-not $directory.StartsWith($recovery+'\',[StringComparison]::OrdinalIgnoreCase)) {throw 'Checkpoint must be a new versioned directory under recovery-artifacts.'}
    $ancestor=$directory
    while($ancestor) {
        if ((Test-Path -LiteralPath $ancestor) -and ((Get-Item -LiteralPath $ancestor).Attributes -band [IO.FileAttributes]::ReparsePoint)) {throw 'Checkpoint links/junctions are forbidden.'}
        $ancestor=Split-Path -Parent $ancestor
    }
    $export=Join-Path $directory 'qa-export'
    $manifest=Join-Path $directory 'export-verification.json'
    if (-not $SelectVerified) {
        if (Test-Path -LiteralPath $directory) {throw 'Refusing to overwrite an existing checkpoint directory.'}
        Assert-PfaFirebaseRouting
        $raw=& (Find-Executable 'node.exe') (Join-Path $PSScriptRoot 'pfa_accounts_check.cjs')
        if ($LASTEXITCODE -ne 0 -or -not ($raw | ConvertFrom-Json).ready) {throw 'Demo identities/profiles not ready; checkpoint not created.'}
        New-Item -ItemType Directory -Path $directory | Out-Null
        $body=@{path=$export;initiatedBy='axiora-explicit-qa-checkpoint';targets=@('auth','firestore','storage')} | ConvertTo-Json -Compress
        $null=Invoke-RestMethod -Uri 'http://127.0.0.1:4400/_admin/export' -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 180 -MaximumRedirection 0
        $python=Require-File (Join-Path $script:PfaRoot 'damage_ai/.venv/Scripts/python.exe')
        & $python (Join-Path $PSScriptRoot 'pfa_verify_checkpoint.py') $export $manifest
        if ($LASTEXITCODE -ne 0) {throw 'Offline checkpoint verification failed. Restore configuration unchanged.'}
    }
    $null=Assert-PfaExport $export $manifest -RequireOriginalAccounts
    # Recheck the full offline structure/roles without creating another manifest.
    $python=Require-File (Join-Path $script:PfaRoot 'damage_ai/.venv/Scripts/python.exe')
    $verify='import runpy,sys; from pathlib import Path; m=runpy.run_path(sys.argv[1],run_name="checkpoint_validation"); m["verify"](Path(sys.argv[2]).resolve()); print("Checkpoint structure and roles: PASS")'
    $verify | & $python - (Join-Path $PSScriptRoot 'pfa_verify_checkpoint.py') $export
    if ($LASTEXITCODE -ne 0) {throw 'Checkpoint structure/roles failed. Restore configuration unchanged.'}
    $pin=[ordered]@{version=1;project='demo-axiora-01';status='VERIFIED';checkpointId=(Split-Path -Leaf $directory);
        importPath=$export.Substring($script:PfaRoot.Length+1).Replace('\','/');
        exportManifest=$manifest.Substring($script:PfaRoot.Length+1).Replace('\','/');
        manifestSha256=(Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash;
        selectedUtc=[DateTime]::UtcNow.ToString('o')}
    $configuration=Join-Path $script:PfaRoot '.axiora-qa-restore.json'
    $temporary=Join-Path $directory ('restore-selection-'+[guid]::NewGuid().ToString('N')+'.json')
    [IO.File]::WriteAllText($temporary,($pin | ConvertTo-Json),[Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $configuration) {
        $backup=Join-Path $directory ('previous-restore-selection-'+[guid]::NewGuid().ToString('N')+'.json')
        [IO.File]::Replace($temporary,$configuration,$backup)
    } else {[IO.File]::Move($temporary,$configuration)}
    Write-Host "VERIFIED checkpoint selected: $export"
    Write-Host 'No emulator restart/import. Checkpoint again after future QA changes; uncheckpointed changes remain volatile.'
} finally {if($lock){$lock.Dispose()}}
