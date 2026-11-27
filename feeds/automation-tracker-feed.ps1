# Daily automations feed for the Automation Tracker. Runs OUTSIDE the agent sandbox. Lists everything that runs by
# itself: Windows scheduled tasks, cron jobs and systemd timers on the server, n8n workflows, Home Assistant
# automations (with plain-language detail) and Claude Code scheduled tasks. The tracker compares this against its
# Notion "Automations & Schedules" database and keeps the database true.
# Redacts, refuses to deliver if anything secret-looking remains, then copies the JSON to the tracker's
# $AGENT_HOME/data/automations-feed.json. Changes nothing on any system.   Usage: .\automation-tracker-feed.ps1 [-NoDeliver]
param([switch]$NoDeliver)
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot '..\lib\team-common.ps1')
$cfg = Get-TeamConfig
$root = $script:Root
$srv = $cfg.versions_ssh_host
$feed = [ordered]@{ collected = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz'); notes = @(); sources = [ordered]@{} }

# 1. Windows scheduled tasks (vendor and OS noise skipped)
if ($IsWindows -or $env:OS -eq 'Windows_NT') {
  try {
    $skip = '^(MicrosoftEdge|OneDrive|GoogleUpdate|Adobe|Opera|Dropbox|NVIDIA|AMD|Zoom|BingWallpaper)'
    $win = foreach ($t in (Get-ScheduledTask | Where-Object { $_.TaskPath -eq '\' -and $_.TaskName -notmatch $skip })) {
      $i = Get-ScheduledTaskInfo $t
      [ordered]@{ name = $t.TaskName; state = "$($t.State)"; last_run = "$($i.LastRunTime)"; last_result = $i.LastTaskResult; next_run = "$($i.NextRunTime)"
        action = (Protect-Text ((($t.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join ' ; ') -replace '\s+', ' ')) }
    }
    $feed.sources['windows_tasks'] = @($win)
  } catch { $feed.notes += "windows tasks failed: $($_.Exception.Message)" }
}

# 2. Server cron lines and systemd timers
try {
  $cron = (& ssh -o BatchMode=yes -o ConnectTimeout=10 $srv 'crontab -l 2>/dev/null | grep -v "^#" | grep -v "^$"' 2>&1) | ForEach-Object { Protect-Text "$_" }
  $timers = (& ssh -o BatchMode=yes -o ConnectTimeout=10 $srv 'systemctl list-timers --all --no-pager 2>/dev/null | awk "NR>1 && \$NF ~ /timer|service/ {print \$(NF-1), \$NF}"' 2>&1) | ForEach-Object { "$_" }
  $feed.sources['server_cron'] = @($cron); $feed.sources['server_systemd_timers'] = @($timers)
} catch { $feed.notes += 'server cron failed' }

# 3. n8n workflows and which are active
try {
  $rows = { param($o) $o | Where-Object { $_ -match '\|' } }
  $all = & $rows (& ssh -o BatchMode=yes -o ConnectTimeout=15 $srv 'docker exec n8n n8n list:workflow 2>/dev/null' 2>&1)
  $act = & $rows (& ssh -o BatchMode=yes -o ConnectTimeout=15 $srv 'docker exec n8n n8n list:workflow --active=true 2>/dev/null' 2>&1)
  $actIds = @($act | ForEach-Object { ($_ -split '\|')[0] })
  $feed.sources['n8n_workflows'] = @($all | ForEach-Object { $p = $_ -split '\|', 2; [ordered]@{ id = $p[0]; name = $p[1]; active = ($actIds -contains $p[0]) } })
} catch { $feed.notes += 'n8n failed' }

# 4. Home Assistant automations with detail. ha_automation_detail.py runs ON the server (piped over ssh) and reads
#    HA_URL and HA_TOKEN from the server's environment file; the token never leaves that machine.
try {
  $raw = (Get-Content (Join-Path $PSScriptRoot 'ha_automation_detail.py') -Raw | & ssh -o BatchMode=yes -o ConnectTimeout=15 $srv 'set -a; . ~/.config/ha-readonly.env; set +a; python3 -' 2>&1 | Out-String)
  if ($raw -notmatch '"collected_utc"') { throw 'collector returned no data' }
  $feed.sources['home_assistant_automations'] = @(($raw | ConvertFrom-Json).automations)
} catch { $feed.notes += "home assistant failed: $($_.Exception.Message)" }

# 5. Claude Code scheduled tasks (names and descriptions only)
try {
  $dir = Join-Path $HOME '.claude\scheduled-tasks'
  if (Test-Path $dir) {
    $feed.sources['claude_scheduled_tasks'] = @(Get-ChildItem $dir -Directory | ForEach-Object {
        $f = Join-Path $_.FullName 'SKILL.md'
        $desc = if (Test-Path $f) { ((Get-Content $f -TotalCount 6) | Where-Object { $_ -like 'description:*' } | Select-Object -First 1) -replace '^description:\s*', '' } else { '' }
        [ordered]@{ name = $_.Name; description = (Protect-Text $desc) } })
  }
} catch { $feed.notes += 'claude scheduled tasks failed' }

$feed.notes += 'Paperclip routines are not collected by this script. Leave Paperclip rows unchanged.'
$json = $feed | ConvertTo-Json -Depth 8 -Compress
if (-not (Test-SecretFree $json)) { Write-TeamLog 'automation-feed' 'ABORT: secret-looking text, not delivered'; Write-Output 'ABORT: secret-looking text'; exit 2 }
$local = Join-Path $root 'feeds\out\automations-feed.json'
New-Item -ItemType Directory -Force (Split-Path $local) | Out-Null
[IO.File]::WriteAllText($local, $json, [Text.UTF8Encoding]::new($false))
Write-TeamLog 'automation-feed' ("written: {0} bytes" -f (Get-Item $local).Length)
if ($NoDeliver) { Write-Output "written (not delivered): $local"; exit 0 }
try { $dest = Send-AgentDataFile $local $cfg.agents.automation_tracker 'automations-feed.json'; Write-TeamLog 'automation-feed' "delivered: $dest"; Write-Output "delivered: $local" }
catch { Write-TeamLog 'automation-feed' "NOT delivered: $($_.Exception.Message)"; Write-Output "not delivered: $($_.Exception.Message)"; exit 1 }
