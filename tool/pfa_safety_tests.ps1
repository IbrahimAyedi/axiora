. (Join-Path $PSScriptRoot 'pfa_common.ps1')
$checks=0
function Get-PfaProcess([int]$ProcessId) {
 if ($ProcessId -eq 10) {return [pscustomobject]@{ProcessId=10;CreationDate=[datetime]'2026-01-01T00:00:00Z';CommandLine="powershell -File $script:PfaWorker -RunId aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}}
 return $null
}
$record=[pscustomobject]@{pid=10;createdUtc=([datetime]'2026-01-01T00:00:00Z').ToUniversalTime().ToString('o');workingDirectory=$script:PfaMobile}
if(-not(Test-PfaRecord $record 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa')){throw 'Valid owned PID rejected'};$checks++
$record.createdUtc=([datetime]'2025-01-01T00:00:00Z').ToUniversalTime().ToString('o')
if(Test-PfaRecord $record 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'){throw 'Reused PID was accepted'};$checks++
$record.createdUtc=([datetime]'2026-01-01T00:00:00Z').ToUniversalTime().ToString('o')
if(Test-PfaRecord $record 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'){throw 'Other-run PID was accepted'};$checks++
$record.workingDirectory='C:\unrelated'
if(Test-PfaRecord $record 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'){throw 'Outside-root metadata was accepted'};$checks++
# Model a slowly populating hub: no immediate missing-emulator failure is allowed.
$script:attempts=0
function Invoke-RestMethod { $script:attempts++;if($script:attempts -lt 3){return @{auth=@{port=9099}}};return @{auth=@{port=9099};firestore=@{port=8085};functions=@{port=5001};storage=@{port=9199}} }
function Get-Listener { return $true }
function Get-LocalHttpStatus { return 401 }
function Start-Sleep {}
Wait-QAEmulators -TimeoutSeconds 15
if($script:attempts -ne 3){throw 'Hub readiness was not retried'};$checks++
# Unknown listeners must fail before any owned process is stopped, including
# runs where previous PID metadata exists.
function Get-Listener([int]$Port) { if($Port -eq 4202){return [pscustomobject]@{OwningProcess=20}};return $null }
function Get-PfaLegacyRoot { return 0 }
function Get-PfaProcess { return [pscustomobject]@{Name='unrelated.exe';ExecutablePath='C:\unrelated.exe'} }
$script:stopped=$false
function Stop-PfaTree { $script:stopped=$true }
$refused=$false
try { Clear-PfaStalePorts -InspectOnly } catch { $refused=$_.Exception.Message -match 'PORT 4202 OCCUPIED BY UNKNOWN PROCESS' }
if(-not $refused -or $script:stopped){throw 'Unknown process was not preserved'};$checks++
"PFA safety checks: $checks PASS"
