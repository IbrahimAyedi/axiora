[CmdletBinding()]
param([string]$DeviceId='', [string]$AvdName='', [switch]$SkipMobile, [switch]$CheckOnly,
    [string]$ImportPath='', [string]$ExportManifest='')
$ErrorActionPreference='Stop'
$global:LASTEXITCODE=0
& (Join-Path $PSScriptRoot 'tool/pfa_run.ps1') @PSBoundParameters

exit $LASTEXITCODE
