# Installs the reset script, the Start menu shortcut and the event-driven scheduled task.
$ErrorActionPreference = 'Stop'
$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -NoExit -ExecutionPolicy Bypass -File `"$PSCommandPath`""
  exit
}

$app  = "$env:ProgramFiles\Reset-WiFi"
$data = "$env:ProgramData\Reset-WiFi"
$ps   = "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"

if (-not (Get-PnpDevice -EA SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\VEN_14C3&DEV_7961*' })) {
  throw 'No MediaTek MT7921 (PCI\VEN_14C3&DEV_7961) found on this PC. Nothing was installed.'
}

New-Item -ItemType Directory $app, $data -Force | Out-Null
# The task runs as SYSTEM, so only administrators may change what it reads
icacls $data /inheritance:r /grant '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
Copy-Item "$PSScriptRoot\Reset-WiFi.ps1" "$app\Reset-WiFi.ps1" -Force

# Windows events that mean the card may be stuck
$events = @(
  @{ Log = 'Microsoft-Windows-NCSI/Operational'                  # connected, but the router stopped answering
     Match = "*[System[EventID=4042]] and *[EventData[Data[@Name='CapabilityChangeReason']='12']]" }
  @{ Log = 'Microsoft-Windows-WLAN-AutoConfig/Operational'       # no access point visible
     Match = "*[System[EventID=8002]] and *[EventData[Data[@Name='ReasonCode']='229396']]" }
  @{ Log = 'System'                                              # driver failed to start
     Match = "*[System[Provider[@Name='mtkwlex'] and EventID=5006]]" }
  @{ Log = 'System'; Delay = 'PT20S'                             # card hung: give Windows 20 s to recover it first
     Match = "*[System[Provider[@Name='mtkwlex'] and EventID=5002]]" }
)
$triggers = foreach ($e in $events) {
  $query = "<QueryList><Query Id=`"0`" Path=`"$($e.Log)`"><Select Path=`"$($e.Log)`">$($e.Match)</Select></Query></QueryList>"
  $delay = if ($e.Delay) { "<Delay>$($e.Delay)</Delay>" }
  "<EventTrigger><Enabled>true</Enabled><Subscription>$([Security.SecurityElement]::Escape($query))</Subscription>$delay</EventTrigger>"
}
Register-ScheduledTask -TaskName 'Auto Reset WiFi' -Force -Xml @"
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Restarts the MediaTek Wi-Fi card when Windows logs that it is stuck.</Description></RegistrationInfo>
  <Triggers>$($triggers -join '')</Triggers>
  <Principals><Principal id="A"><UserId>S-1-5-18</UserId><RunLevel>HighestAvailable</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
    <Priority>4</Priority>
  </Settings>
  <Actions Context="A"><Exec>
    <Command>$ps</Command>
    <Arguments>-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$app\Reset-WiFi.ps1" -Auto</Arguments>
  </Exec></Actions>
</Task>
"@ | Out-Null

$lnk = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Reset-WiFi.lnk"
if (-not (Test-Path $lnk)) {
  $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
  $s.TargetPath = $ps
  $s.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$app\Reset-WiFi.ps1`""
  $s.IconLocation = "$env:windir\System32\netshell.dll,0"
  $s.Save()
  # Byte 21, bit 0x20 of a .lnk file is "Run as administrator"
  $b = [IO.File]::ReadAllBytes($lnk); $b[21] = $b[21] -bor 0x20; [IO.File]::WriteAllBytes($lnk, $b)
}
Write-Host "Installed. Log: $data\log.txt"
