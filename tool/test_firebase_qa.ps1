# Exercise strict production authorization and isolated password-only QA in
# separate emulator sessions. The demo-only setting is always restored.
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$settingsPath = Join-Path $root 'functions/.env.demo-axiora-01'
$utf8 = New-Object System.Text.UTF8Encoding($false)
Push-Location -LiteralPath $root
try {
    & npm.cmd --prefix functions run build
    if ($LASTEXITCODE -ne 0) { throw 'Functions build failed.' }
    $env:FUNCTIONS_DISCOVERY_TIMEOUT = '60'
    $settings = [IO.File]::ReadAllText($settingsPath)
    if ($settings -notmatch '(?m)^AXIORA_EMULATOR_ADMIN_MFA_BYPASS=true\r?$') {
        throw 'Expected the canonical demo-only QA setting; no configuration changed.'
    }
    try {
        [IO.File]::WriteAllText($settingsPath,
            $settings.Replace('AXIORA_EMULATOR_ADMIN_MFA_BYPASS=true', 'AXIORA_EMULATOR_ADMIN_MFA_BYPASS=false'), $utf8)
        & firebase.cmd emulators:exec --config firebase.local.proposed.json --project demo-axiora-01 `
            --only auth,firestore,functions,storage 'node tool/run_firebase_qa.cjs --strict'
        $strictResult = $LASTEXITCODE
    } finally {
        [IO.File]::WriteAllText($settingsPath, $settings, $utf8)
    }
    & firebase.cmd emulators:exec --config firebase.qa.json --project demo-axiora-01 `
        --only auth,firestore,functions,storage 'node tool/run_firebase_qa.cjs'
    $qaResult = $LASTEXITCODE
    if ($strictResult -ne 0 -or $qaResult -ne 0) {
        throw 'Firebase validation failed. See build/firebase-migration/*qa-results.json.'
    }
    Write-Output 'STRICT_AUTHORIZATION_AND_LOCAL_QA=PASS'
} finally { Pop-Location }
