. (Join-Path $PSScriptRoot 'pfa_common.ps1')
$state=Read-PfaState
foreach($pair in @(@('Firebase Auth',9099),@('Firestore',8085),@('Functions',5001),@('Storage',9199))) {
    try {$value=if(Test-LocalTcpPort -HostName '127.0.0.1' -Port $pair[1] -TimeoutMilliseconds 1000){'UP'}else{'DOWN'}}
    catch {Write-Warning $_.Exception.Message;$value='DOWN'}
    Write-Host "$($pair[0]): $value"
}
foreach($item in @(@('OCR','http://127.0.0.1:5050/api/documents/health','ocr'),@('Damage','http://127.0.0.1:5051/health','damage'),@('Admin','http://127.0.0.1:4202/',''))) {
    $value=if(Test-ServiceHealth $item[1] $item[2]){'UP'}else{'DOWN'}
    Write-Host "$($item[0]): $value"
}
$device='DISCONNECTED';$app='NOT_DETECTED'
if($state){
    $marker=Join-Path $script:PfaLogs "$($state.runId)-android.json"
    if(Test-Path -LiteralPath $marker){
        $android=Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json
        $adb=Get-PfaAdb
        if($android.deviceId -in @(Get-AndroidDevices $adb)){
            $device='CONNECTED'
            $appId=(& $adb -s $android.deviceId shell pidof com.example.smart_constat 2>$null | Out-String).Trim()
            if($appId){$app='RUNNING'}
        }
    }
}
if($device -eq 'DISCONNECTED'){
    $adb=Get-PfaAdb
    $available=@(Get-AndroidDevices $adb)
    if($available.Count){
        $device='CONNECTED'
        $appId=(& $adb -s $available[0] shell pidof com.example.smart_constat 2>$null | Out-String).Trim()
        if($appId){$app='RUNNING'}
    }
}
Write-Host "Android device: $device"
Write-Host "Flutter app: $app"
