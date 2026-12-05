# Compatibility entry point for the complete isolated Firebase test workflow.
$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'tool/test_firebase_qa.ps1')
