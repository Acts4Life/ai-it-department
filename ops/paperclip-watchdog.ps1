# Run every 15 minutes. If Paperclip is down twice in a row (20 s apart), runs paperclip-autostart.ps1.
# Sends nothing. Log: watchdog.log (only writes when something is wrong or recovered).
$ErrorActionPreference = 'Continue'
Set-Location $PSScriptRoot
$log = Join-Path $PSScriptRoot 'watchdog.log'
function L($m) { "{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m | Add-Content $log }
function Test-Health { try { return ((Invoke-WebRequest -UseBasicParsing -TimeoutSec 8 http://127.0.0.1:3100/api/health).StatusCode -eq 200) } catch { return $false } }
if (Test-Health) { exit 0 }
Start-Sleep -Seconds 20
if (Test-Health) { exit 0 }   # a blip, or a backup or restart in progress
L 'Paperclip DOWN twice, running autostart'
& pwsh -NoProfile -File (Join-Path $PSScriptRoot 'paperclip-autostart.ps1') 2>&1 | Out-Null
Start-Sleep -Seconds 10
L ("after autostart: " + $(if (Test-Health) { 'RECOVERED' } else { 'STILL DOWN (needs a look)' }))
