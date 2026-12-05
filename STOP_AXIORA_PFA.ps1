[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
try {
    . (Join-Path $PSScriptRoot 'tool/pfa_common.ps1')
    Stop-PfaRun
} catch { Write-Error $_.Exception.Message -ErrorAction Continue; exit 1 }
