# Daily off-volume backup of Paperclip's state to backups/paperclip-<timestamp>.tgz, keeping 14 days.
# Includes agent charters and companies, workspaces, task workspaces and the newest database dump (Paperclip makes one hourly).
# Deliberately EXCLUDES secrets, AI logins and runtime: they hold keys or are regenerable. After a restore you sign in again.
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot '..\lib\team-common.ps1')
$cfg = Get-TeamConfig
$log = Join-Path $PSScriptRoot 'backup.log'
function L($m) { "{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m | Add-Content $log }
$c = $cfg.paperclip.container
$state = docker inspect -f '{{.State.Running}}' $c 2>&1
if ("$state" -ne 'true') { L "skipped: container not running ($state)"; exit 0 }
$dest = Join-Path $PSScriptRoot 'backups'
New-Item -ItemType Directory -Force $dest | Out-Null
$out = Join-Path $dest ("paperclip-{0}.tgz" -f (Get-Date -Format 'yyyyMMdd-HHmm'))
docker exec $c sh -c "cd $($cfg.paperclip.instance_path) && tar czf /tmp/pc-backup.tgz companies workspaces isolated-workspaces `$(ls -t data/backups/*.sql.gz 2>/dev/null | head -1)" 2>&1 | ForEach-Object { L "  tar: $_" }
docker cp "${c}:/tmp/pc-backup.tgz" $out 2>&1 | ForEach-Object { L "  cp: $_" }
docker exec $c rm -f /tmp/pc-backup.tgz | Out-Null
if (Test-Path $out) { L ("ok {0} ({1:N0} bytes)" -f $out, (Get-Item $out).Length) } else { L 'FAILED: no file produced' }
Get-ChildItem $dest -Filter 'paperclip-*.tgz' | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-14) } | ForEach-Object { L "pruned $($_.Name)"; Remove-Item $_.FullName }
