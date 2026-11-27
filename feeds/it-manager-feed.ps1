# Daily host snapshot for the IT Manager. Runs OUTSIDE the agent sandbox with your normal access, before the manager's
# morning routine. The manager's container cannot see your servers, scheduled tasks or disks, so without this file its
# "health check" could only inspect itself.
#
# Sections: 1 the daily report's raw host data, 2 live versions (from researcher-feed.ps1), 3 Windows scheduled tasks
# with what their result codes mean, 4 disk space plus Paperclip's own disk use with a 14-day trend, 5 network and
# storage read from a status-first-dashboard status.json on the server (no firewall API calls).
# Redacts, refuses to deliver if anything secret-looking remains, then copies the file to $AGENT_HOME/data/host.md.
# Changes nothing on any system.   Usage: .\it-manager-feed.ps1 [-NoDeliver]
param([switch]$NoDeliver)
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot '..\lib\team-common.ps1')
$cfg = Get-TeamConfig
$root = $script:Root
$sb = New-Object System.Text.StringBuilder
function Add([string]$s) { [void]$sb.AppendLine($s) }

Add "# Host snapshot for the IT Manager (collected $(Get-Date -Format 'yyyy-MM-dd HH:mm'); read-only; no secrets)"
Add "Rebuilt daily. If this file is older than 2 days, say so. It is your only evidence for anything outside your container: cite it by section number."
Add ""

# ---- 1. host data from the daily report ----
Add "## 1. Host snapshot (raw data from the daily health report)"
$hf = Get-ChildItem (Join-Path $root 'daily-report\data') -Filter 'health-*.txt' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($hf) { Add "file: $($hf.Name)"; Add (Protect-Text ((Get-Content $hf.FullName -Raw) -replace "`r", '').Trim()) } else { Add 'not available (no snapshot file found)' }
Add ""

# ---- 2. versions ----
Add "## 2. Live versions (from the researcher's versions feed)"
$vf = Join-Path $root 'feeds\out\versions.md'
if (Test-Path $vf) {
  $v = (Get-Content $vf -Raw) -replace "`r", ''
  $cut = $v.IndexOf('### Installed Windows programs'); if ($cut -gt 0) { $v = $v.Substring(0, $cut) }
  Add $v.Trim()
} else { Add 'not available (versions feed missing)' }
Add ""

# ---- 3. scheduled tasks (Windows only) ----
Add "## 3. Scheduled tasks on the workstation"
if ($IsWindows -or $env:OS -eq 'Windows_NT') {
  Add "Exit codes: 0 = OK. 0x1 = the script returned failure (read its log). 0x41301 = running now. 0x41303 = never run. 0xC000013A = the process was stopped (logoff or Ctrl+C), not a crash. 0x80070002 = a file in the task's path is missing or moved."
  Add "name | state | last run | last result | next run"
  $map = @{ '0' = 'OK'; '1' = 'FAILED (script returned 1)'; '267009' = 'running'; '267011' = 'never run'; '3221225786' = 'STOPPED (0xC000013A, not a crash)' }
  foreach ($t in (Get-ScheduledTask | Where-Object { $_.TaskPath -eq '\' -and $_.TaskName -match $cfg.windows_task_pattern } | Sort-Object TaskName)) {
    $i = $t | Get-ScheduledTaskInfo
    $r = [int64]$i.LastTaskResult; if ($r -lt 0) { $r += 4294967296 }
    $txt = if ($map.ContainsKey([string]$r)) { $map[[string]$r] } else { ('0x{0:X}' -f $r) }
    $nr = if ($i.NextRunTime -and $i.NextRunTime.Year -gt 2000) { $i.NextRunTime.ToString('yyyy-MM-dd HH:mm') } else { 'none' }
    $lr = if ($i.LastRunTime -and $i.LastRunTime.Year -gt 2000) { $i.LastRunTime.ToString('yyyy-MM-dd HH:mm') } else { 'never' }
    Add ("{0} | {1} | {2} | {3} | {4}" -f $t.TaskName, $t.State, $lr, $txt, $nr)
  }
} else { Add 'not a Windows machine: see the cron and systemd section of the automations feed instead' }
Add ""

# ---- 4. disks and Paperclip's own disk use ----
Add "## 4. Disks and Paperclip's own disk use"
foreach ($d in (Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Used -gt 0 })) { Add ("{0}: free {1} GB, used {2} GB" -f $d.Name, [math]::Round($d.Free / 1GB, 1), [math]::Round($d.Used / 1GB, 1)) }
$inst = $cfg.paperclip.instance_path
$du = (& docker exec $cfg.paperclip.container sh -c "du -sk $inst/runtime $inst/db $inst/data $inst/isolated-workspaces 2>/dev/null" 2>&1 | Out-String)
$sessGb = 0
foreach ($ln in ($du -split "`r?`n")) { if ($ln -match '^(\d+)\s+(\S+)') { $gb = [math]::Round([double]$Matches[1] / 1MB, 2); Add ("paperclip {0}: {1} GB" -f (Split-Path $Matches[2] -Leaf), $gb); if ($Matches[2] -like '*runtime') { $sessGb = $gb } } }
$hist = Join-Path $root 'feeds\out\disk-history.csv'
New-Item -ItemType Directory -Force (Split-Path $hist) | Out-Null
if (-not (Test-Path $hist)) { 'date,system_free_gb,paperclip_runtime_gb' | Set-Content $hist }
$today = Get-Date -Format 'yyyy-MM-dd'
$sys = Get-PSDrive -PSProvider FileSystem | Sort-Object Used -Descending | Select-Object -First 1
if (-not (Select-String -Path $hist -Pattern "^$today," -Quiet)) { "{0},{1},{2}" -f $today, [math]::Round($sys.Free / 1GB, 1), $sessGb | Add-Content $hist }
Add "Trend (date, system drive free GB, Paperclip runtime GB), last 14 days. Judge growth weekly, not daily:"
Get-Content $hist | Select-Object -Last 15 | ForEach-Object { Add $_ }
Add ""

# ---- 5. network and storage, read from the status dashboard's output on the server ----
Add "## 5. Network and storage (from the status dashboard's status.json; this feed makes no firewall or NAS API calls)"
$net = @"
python3 - <<'PY'
import json, time
try:
    s = json.load(open("$($cfg.status_json_on_host)"))
except Exception as e:
    print("status.json not readable:", type(e).__name__); raise SystemExit
print("status.json age: %d s" % int(time.time() - s.get("generated", 0)))
n = s.get("nas") or {}
for p in n.get("pools", []):
    print("NAS pool %s: %s, healthy=%s, %s%% used" % (p.get("name"), p.get("status"), p.get("healthy"), p.get("pct")))
for a in n.get("alerts", []):
    print("NAS alert [%s]: %s" % (a.get("level"), a.get("text")))
w = s.get("wan") or {}
print("internet: %s ms to %s" % (w.get("rtt"), w.get("addr")))
for h in s.get("hosts", []):
    print("host %s (%s): %s, %s ms" % (h.get("name"), h.get("role"), "up" if h.get("up") else "DOWN", h.get("rtt")))
for a in (s.get("attention") or [])[:6]:
    print("attention [%s]: %s" % (a.get("level"), a.get("title")))
cut = time.time() - 7 * 86400
for e in sorted([e for e in s.get("events", []) if e.get("ts", 0) >= cut], key=lambda x: x["ts"]):
    print("event %s  %s" % (time.strftime("%Y-%m-%d %H:%M", time.localtime(e["ts"])), e.get("text")))
PY
"@
$netOut = Invoke-HostScript $cfg.versions_ssh_host $net
Add $(if ($netOut -and -not (Test-SshFailure $netOut)) { $netOut } else { 'not available (could not read status.json on the server)' })
Add ""
Add "## 6. Not visible in this file: firewall rules, Wi-Fi client detail, NAS app internals, smart-home entities, phones and laptops. Say 'not visible from here' for those."

$text = ConvertTo-PlainText $sb.ToString()
if (-not (Test-SecretFree $text)) { Write-TeamLog 'it-manager-feed' 'ABORT: secret-looking text, not delivered'; Write-Output 'ABORT: secret-looking text'; exit 2 }
$local = Join-Path $root 'feeds\out\host.md'
[IO.File]::WriteAllText($local, $text, [Text.UTF8Encoding]::new($false))
Write-TeamLog 'it-manager-feed' ("written: {0} bytes" -f (Get-Item $local).Length)
if ($NoDeliver) { Write-Output "written (not delivered): $local"; exit 0 }
try { $dest = Send-AgentDataFile $local $cfg.agents.it_manager 'host.md'; Write-TeamLog 'it-manager-feed' "delivered: $dest"; Write-Output "delivered: $local" }
catch { Write-TeamLog 'it-manager-feed' "NOT delivered: $($_.Exception.Message)"; Write-Output "not delivered: $($_.Exception.Message)"; exit 1 }
