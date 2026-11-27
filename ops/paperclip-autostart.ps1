# Starts the Podman machine (if used) and Paperclip after logon or boot. Safe to run when already up. Log: autostart.log
$ErrorActionPreference = 'Continue'
Set-Location $PSScriptRoot
$log = Join-Path $PSScriptRoot 'autostart.log'
function L($m) { "{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m | Add-Content $log }
L 'autostart begin'
if (Get-Command podman -ErrorAction SilentlyContinue) {
  $running = (podman machine list --format '{{.Running}}' 2>&1 | Out-String) -match 'true'
  if (-not $running) { L 'starting podman machine'; podman machine start 2>&1 | Select-Object -Last 2 | ForEach-Object { L "  $_" }; Start-Sleep 5 }
}
& (Join-Path $PSScriptRoot 'paperclip.ps1') up 2>&1 | Select-Object -Last 3 | ForEach-Object { L "  $_" }
$ok = $false
foreach ($i in 1..12) {
  try { if ((Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 http://127.0.0.1:3100/api/health).StatusCode -eq 200) { $ok = $true; break } } catch { Start-Sleep 5 }
}
L ("health " + $(if ($ok) { 'OK' } else { 'FAILED after 60s' }))
