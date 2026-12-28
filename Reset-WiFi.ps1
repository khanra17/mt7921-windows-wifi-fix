# Restarts the MediaTek Wi-Fi card. -Auto: started by Windows events, resets only if the card is really stuck.
param([switch]$Auto)
$dir="$env:ProgramData\Reset-WiFi"; $log="$dir\log.txt"; $stamp="$dir\resets.txt"
$pnputil="$env:windir\System32\pnputil.exe"
function Log($m){ "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss.f') $m" | Add-Content $log; if(-not $Auto){Write-Host $m} }
if((Test-Path $log) -and (Get-Item $log).Length -gt 200KB){ Get-Content $log -Tail 300 | Set-Content "$log.tmp"; Move-Item "$log.tmp" $log -Force }

# Fast lookup of the card; slower search only if the driver is not loaded
function Find-Card {
  $x=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\mtkwlex\Enum' -EA SilentlyContinue).'0'
  if(-not $x){ $x=(Get-PnpDevice -PresentOnly -EA SilentlyContinue | Where-Object {$_.InstanceId -like 'PCI\VEN_14C3&DEV_7961*'} | Select-Object -First 1).InstanceId }
  $x
}
function Wait-Card($sec){ $e=(Get-Date).AddSeconds($sec); do{ $x=Find-Card; if($x){return $x}; Start-Sleep -Milliseconds 500 }while((Get-Date) -lt $e) }

# Card has dropped off the PCIe bus (not in Device Manager): rescan, then restart only the slot it sits in
function Restore-MissingCard {
  Log 'MISSING: card is gone from the PCIe bus'
  $null=& $pnputil /scan-devices; $x=Wait-Card 4
  if($x){ Log 'came back after bus rescan'; return $x }
  $port=Get-PnpDevice -EA SilentlyContinue | Where-Object {$_.InstanceId -like 'PCI\VEN_14C3&DEV_7961*'} | ForEach-Object {
    (Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName DEVPKEY_Device_LastKnownParent -EA SilentlyContinue).Data } |
    Where-Object { $_ -like 'PCI\*' -and (Get-PnpDevice -InstanceId $_ -EA SilentlyContinue).Present } | Select-Object -First 1
  if(-not $port){ Log 'cannot tell which slot the card was in, giving up'; return }
  # Safety: never touch a slot that has any other device behind it
  $kids=(Get-PnpDeviceProperty -InstanceId $port -KeyName DEVPKEY_Device_Children -EA SilentlyContinue).Data
  if($kids){ Log "slot is in use by $kids, giving up"; return }
  foreach($try in 1..2){
    $null=& $pnputil /disable-device "$port"; $c1=$LASTEXITCODE; Start-Sleep 2
    $null=& $pnputil /enable-device "$port";  $c2=$LASTEXITCODE
    $null=& $pnputil /scan-devices; $x=Wait-Card 6
    Log "slot restart ${try}: codes $c1/$c2, card $(if($x){'CAME BACK'}else{'still missing'})"
    if($x){ return $x }
  }
}
$id=Find-Card

# Returns why the card needs a reset, or $null (after logging why not)
function Get-StuckReason {
  $d=Get-PnpDevice -InstanceId $id -EA SilentlyContinue
  if("$($d.Problem)" -match 'DISABLED|^22$'){ Log 'skip: adapter is disabled'; return }
  if($d.Status -ne 'OK'){ return "driver did not start ($($d.Problem))" }
  $a=Get-NetAdapter -Physical | Where-Object {$_.PnPDeviceID -eq $id} | Select-Object -First 1
  $gw=if($a){(Get-NetRoute -InterfaceIndex $a.ifIndex -DestinationPrefix '0.0.0.0/0' -EA SilentlyContinue | Select-Object -First 1).NextHop}
  if($a.Status -eq 'Up' -and $gw){
    $p=New-Object Net.NetworkInformation.Ping
    foreach($i in 1..3){ try{ if($p.Send($gw,700).Status -eq 'Success'){ Log "skip: router $gw answers"; return } }catch{} }
    return "connected but router $gw is not answering"
  }
  Start-Sleep 3   # give a normal scan/reconnect one chance
  if((Get-NetAdapter -Physical | Where-Object {$_.PnPDeviceID -eq $id}).Status -eq 'Up'){ Log 'skip: reconnected by itself'; return }
  if((netsh wlan show interfaces | Out-String) -match 'Software Off|Hardware Off'){ Log 'skip: Wi-Fi is switched off'; return }
  $n=netsh wlan show networks | Out-String
  if($n -match 'SSID \d+ :'){ Log 'skip: card still sees networks'; return }
  if($n -match 'location|elevation|denied'){ Log 'skip: cannot list networks'; return }
  'card sees no networks at all'
}

if($Auto){
  # Limits: 20 s between resets, 4 per 10 min (so a router outage cannot cause endless resets)
  $now=Get-Date
  $recent=@(Get-Content $stamp -EA SilentlyContinue | ForEach-Object {[datetime]::Parse($_,[cultureinfo]::InvariantCulture)} | Where-Object {$_ -gt $now.AddMinutes(-10)})
  if($recent.Count -ge 4){ Log 'skip: already reset 4 times in 10 minutes'; exit }
  if($recent.Count){ $left=20000-($now-$recent[-1]).TotalMilliseconds; if($left -gt 0){ Start-Sleep -Milliseconds $left } }
  $why=if($id){Get-StuckReason}else{'card is missing'}
  if(-not $why){ exit }
  Log "STUCK: $why"
  @(Get-Content $stamp -EA SilentlyContinue | Select-Object -Last 9)+(Get-Date).ToString('s') | Set-Content $stamp
}

if(-not $id){
  # The card sometimes needs a while without being touched before it answers again
  foreach($wait in 0,15,45){ if($wait){ Start-Sleep $wait }; $id=Find-Card; if(-not $id){ $id=Restore-MissingCard }; if($id){ break } }
  if(-not $id){ Log 'FAILED: card did not come back, a full shutdown is needed'; exit 1 }
  Start-Sleep 3
  if((Get-PnpDevice -InstanceId $id -EA SilentlyContinue).Status -eq 'OK'){ Log 'card is running again'; exit }
}
foreach($try in 1..3){
  $t=[Diagnostics.Stopwatch]::StartNew()
  if($try -eq 1){ $null=& $pnputil /restart-device "$id" }
  else { $null=& $pnputil /disable-device "$id"; $null=& $pnputil /enable-device "$id" }
  $rc=$LASTEXITCODE
  $ok=(Get-PnpDevice -InstanceId $id -EA SilentlyContinue).Status -eq 'OK'
  Log ("restart {0}: {1} in {2:n1} s (code {3})" -f $try,$(if($ok){'card started'}else{'CARD DID NOT START'}),$t.Elapsed.TotalSeconds,$rc)
  if($ok -and $rc -eq 0){ break }
}
