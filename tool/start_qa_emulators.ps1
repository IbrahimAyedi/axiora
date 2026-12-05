param(
  [string]$ProjectId = 'demo-axiora-01',
  [string]$ImportPath = '',
  [string]$ExportManifest = ''
)

$ErrorActionPreference = 'Stop'
if ($ProjectId -ne 'demo-axiora-01') {
  throw 'QA emulator project ID must be demo-axiora-01.'
}

$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$jdkHome = 'C:\Program Files\Java\jdk-21.0.12'
if (-not (Test-Path -LiteralPath (Join-Path $jdkHome 'bin/java.exe'))) {
  throw "Required QA JDK 21 is missing: $jdkHome"
}
. (Join-Path $PSScriptRoot 'pfa_qa.ps1')
Assert-PfaFirebaseStopped
$selection=Resolve-PfaRestoreSelection $ImportPath $ExportManifest
$ImportPath=$selection.ImportPath;$ExportManifest=$selection.ExportManifest
$ImportPath=Assert-PfaExport $ImportPath $ExportManifest -RequireOriginalAccounts
$importArgs = @('--import', $ImportPath)
$previousJavaHome = $env:JAVA_HOME
$previousPath = $env:PATH
$previousEnvironment=@{}
foreach($key in @('GCLOUD_PROJECT','GOOGLE_CLOUD_PROJECT','GOOGLE_CLOUD_QUOTA_PROJECT','AXIORA_FIREBASE_PROJECT_ID','FIREBASE_AUTH_EMULATOR_HOST','FIRESTORE_EMULATOR_HOST','FIREBASE_STORAGE_EMULATOR_HOST','GOOGLE_APPLICATION_CREDENTIALS','AXIORA_FIREBASE_CREDENTIALS','FUNCTIONS_DISCOVERY_TIMEOUT')) {
  $previousEnvironment[$key]=[Environment]::GetEnvironmentVariable($key,'Process')
}
Push-Location $projectRoot
try {
  # Firebase CLI spawns java from PATH; JAVA_HOME alone does not select it.
  # Scope this override to this launcher and its children, never Windows settings.
  $env:JAVA_HOME = $jdkHome
  $env:PATH = (Join-Path $jdkHome 'bin') + ';' + $previousPath
  $env:GCLOUD_PROJECT='demo-axiora-01';$env:GOOGLE_CLOUD_PROJECT='demo-axiora-01'
  $env:GOOGLE_CLOUD_QUOTA_PROJECT='demo-axiora-01';$env:AXIORA_FIREBASE_PROJECT_ID='demo-axiora-01'
  $env:FIREBASE_AUTH_EMULATOR_HOST='127.0.0.1:9099';$env:FIRESTORE_EMULATOR_HOST='127.0.0.1:8085';$env:FIREBASE_STORAGE_EMULATOR_HOST='127.0.0.1:9199'
  $env:GOOGLE_APPLICATION_CREDENTIALS=$null;$env:AXIORA_FIREBASE_CREDENTIALS=$null
  Write-Host "Firebase QA Java: $((Get-Command java.exe).Source)"
  & java.exe --version
  if ($LASTEXITCODE -ne 0) { throw 'QA JDK 21 verification failed.' }
  & npm.cmd --prefix functions run build
  if ($LASTEXITCODE -ne 0) { throw 'Functions build failed.' }

  # The local Node 24 fallback can exceed Firebase CLI's 10-second discovery
  # default even though the declared Functions runtime is Node 22.
  $env:FUNCTIONS_DISCOVERY_TIMEOUT = '60'
  Assert-PfaFirebaseStopped
  $null=Assert-PfaExport $ImportPath $ExportManifest -RequireOriginalAccounts
  & firebase.cmd emulators:start `
    --only auth,firestore,functions,storage `
    --config firebase.qa.json `
    --project $ProjectId @importArgs
  if ($LASTEXITCODE -ne 0) { throw 'Firebase emulators exited with an error.' }
} finally {
  $env:JAVA_HOME = $previousJavaHome
  $env:PATH = $previousPath
  foreach($key in $previousEnvironment.Keys) {[Environment]::SetEnvironmentVariable($key,$previousEnvironment[$key],'Process')}
  Pop-Location
}
