# Dedicated child of run-axiora.ps1. No Firebase or database environment is loaded.
param([Parameter(Mandatory=$true)][string]$Project, [Parameter(Mandatory=$true)][string]$Flutter)
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $Project
function SafeLine([string]$Line) {
    if ($Line -match '(?i)bearer|authorization|password|access.?token|refresh.?token|eyJ[\w-]+\.[\w-]+\.[\w-]+') { [Console]::WriteLine('[private output suppressed]') }
    else { [Console]::WriteLine($Line) }
}
# Own an independent, open input pipe. Inheriting the launching console's stdin
# lets Flutter receive EOF and quit as soon as that console command completes.
$child = New-Object System.Diagnostics.Process
$child.StartInfo.FileName = $env:ComSpec
$child.StartInfo.Arguments = '/d /s /c ""' + $Flutter + '" run --no-pub -d emulator-5554 --dart-define=USE_LOCAL_BACKEND=true --dart-define=LOCAL_BACKEND_ENV=flutter-e2e"'
$child.StartInfo.WorkingDirectory = $Project
$child.StartInfo.UseShellExecute = $false
$child.StartInfo.CreateNoWindow = $true
$child.StartInfo.RedirectStandardInput = $true
$child.StartInfo.RedirectStandardOutput = $true
$child.StartInfo.RedirectStandardError = $true
try {
    $null = $child.Start()
    $outLine = $child.StandardOutput.ReadLineAsync()
    $errLine = $child.StandardError.ReadLineAsync()
    while ($null -ne $outLine -or $null -ne $errLine) {
        if ($null -ne $outLine -and $outLine.IsCompleted) {
            $line = $outLine.GetAwaiter().GetResult()
            if ($null -eq $line) { $outLine = $null }
            else { SafeLine $line; $outLine = $child.StandardOutput.ReadLineAsync() }
        }
        if ($null -ne $errLine -and $errLine.IsCompleted) {
            $line = $errLine.GetAwaiter().GetResult()
            if ($null -eq $line) { $errLine = $null }
            else { SafeLine $line; $errLine = $child.StandardError.ReadLineAsync() }
        }
        Start-Sleep -Milliseconds 50
    }
    $child.WaitForExit()
    if ($child.ExitCode -ne 0) { throw 'Flutter stopped with an error. See the launch log.' }
} finally { $child.Dispose() }
