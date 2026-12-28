# Removes everything Install.ps1 added.
$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -NoExit -ExecutionPolicy Bypass -File `"$PSCommandPath`""
  exit
}
Unregister-ScheduledTask -TaskName 'Auto Reset WiFi' -Confirm:$false -EA SilentlyContinue
Remove-Item "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Reset-WiFi.lnk" -EA SilentlyContinue
Remove-Item "$env:ProgramFiles\Reset-WiFi\Reset-WiFi.ps1" -EA SilentlyContinue
Remove-Item "$env:ProgramData\Reset-WiFi\log.txt", "$env:ProgramData\Reset-WiFi\resets.txt" -EA SilentlyContinue
foreach ($d in "$env:ProgramFiles\Reset-WiFi", "$env:ProgramData\Reset-WiFi") {
  if ((Test-Path $d) -and -not (Get-ChildItem $d -Force)) { Remove-Item $d }   # keep folders holding other files
}
Write-Host 'Removed.'
