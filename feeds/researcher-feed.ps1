# Daily version feed for the Researcher. Runs OUTSIDE the agent sandbox. Collects what is actually installed so the
# Researcher compares "you run X, latest is Y" against facts instead of guessing: the Linux server (fixed read-only
# commands over ssh), this workstation (registry and CLI --version) and the Paperclip container itself.
# Uses no tokens or logins. Redacts, refuses to deliver if anything secret-looking remains, then copies the file to
# the Researcher's $AGENT_HOME/data/versions.md.   Usage: .\researcher-feed.ps1 [-NoDeliver]
param([switch]$NoDeliver)
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot '..\lib\team-common.ps1')
$cfg = Get-TeamConfig
$root = $script:Root

function Get-Ver([string]$Exe, [string[]]$ArgList) {
  try { $o = (& $Exe @ArgList 2>&1 | Out-String).Trim(); return (@($o -split "`r?`n" | Where-Object { $_.Trim() }))[0] } catch { return 'not available' }
}

$sb = New-Object System.Text.StringBuilder
function Add([string]$s) { [void]$sb.AppendLine($s) }
Add "# Live versions (collected $(Get-Date -Format 'yyyy-MM-dd HH:mm'); read-only; no secrets)"
Add "Rebuilt every morning. If this file is older than 2 days, say so. 'not available' means the collector could not read it, not that it is missing."
Add ""

Add "## $($cfg.versions_ssh_host) (Linux server)"
$server = @'
echo "os: $(. /etc/os-release; echo $PRETTY_NAME)"
echo "kernel: $(uname -r)"
echo "docker: $(docker --version 2>&1)"
echo "tailscale: $(tailscale version 2>/dev/null | head -1)"
echo "uptime: $(uptime -p)"
free -m | awk 'NR==2{print "ram_mb: total "$2" used "$3" available "$7} NR==3{print "swap_mb: total "$2" used "$3}'
echo "home_assistant: $(docker exec homeassistant python3 -c 'import homeassistant.const as c;print(c.__version__)' 2>/dev/null | tail -1)"
echo "n8n: $(docker exec n8n n8n --version 2>/dev/null | tail -1)"
echo "--- containers (name | image | status)"
docker ps --format '{{.Names}} | {{.Image}} | {{.Status}}'
'@
$out = Invoke-HostScript $cfg.versions_ssh_host $server
if (-not $out -or (Test-SshFailure $out)) { Add 'not available (ssh failed)' } else { Add $out }
Add ""

Add "## Workstation"
if ($IsWindows -or $env:OS -eq 'Windows_NT') {
  $os = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
  $winName = if ([int]$os.CurrentBuild -ge 22000) { 'Windows 11' } else { [string]$os.ProductName }
  Add "windows: $winName $($os.DisplayVersion) build $($os.CurrentBuild).$($os.UBR)"
}
foreach ($tool in @(@('git', '--version'), @('node', '-v'), @('python', '--version'), @('podman', '--version'), @('codex', '--version'), @('claude', '--version'), @('tailscale', 'version'))) {
  Add ("{0}: {1}" -f $tool[0], (Get-Ver $tool[0] @($tool[1])))
}
Add "pwsh: $($PSVersionTable.PSVersion)"
Add ""

Add "### Paperclip (container $($cfg.paperclip.container))"
$pc = (& docker exec $cfg.paperclip.container sh -c 'echo "paperclip_server_package: $(grep -m1 "\"version\"" /app/server/package.json | tr -d " ,\"")"; echo "codex_cli_in_container: $(codex --version 2>&1 | head -1)"' 2>&1 | Out-String).Trim()
Add $(if ($pc) { Protect-Text $pc } else { 'not available' })
Add ""

if ($IsWindows -or $env:OS -eq 'Windows_NT') {
  Add "### Installed Windows programs (name, version; runtimes and games filtered)"
  $skip = '(?i)redistributable|runtime|sdk|targeting pack|update for|hotfix|\.NET|steam|epic games|launcher'
  $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
  $apps = foreach ($k in $keys) { Get-ItemProperty $k -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and $_.DisplayVersion -and -not $_.SystemComponent -and $_.DisplayName -notmatch $skip } | ForEach-Object { "{0} {1}" -f $_.DisplayName.Trim(), $_.DisplayVersion } }
  $apps | Sort-Object -Unique | ForEach-Object { Add "- $_" }
  Add ""
}
Add "### Not collected on purpose: firewall firmware (rate-limited API), subscription plans and costs. Ask; do not guess."

$text = ConvertTo-PlainText $sb.ToString()
if (-not (Test-SecretFree $text)) { Write-TeamLog 'researcher-feed' 'ABORT: secret-looking text, not delivered'; Write-Output 'ABORT: secret-looking text'; exit 2 }
$local = Join-Path $root 'feeds\out\versions.md'
New-Item -ItemType Directory -Force (Split-Path $local) | Out-Null
[IO.File]::WriteAllText($local, $text, [Text.UTF8Encoding]::new($false))
Write-TeamLog 'researcher-feed' ("written: {0} bytes" -f (Get-Item $local).Length)
if ($NoDeliver) { Write-Output "written (not delivered): $local"; exit 0 }
try { $dest = Send-AgentDataFile $local $cfg.agents.researcher 'versions.md'; Write-TeamLog 'researcher-feed' "delivered: $dest"; Write-Output "delivered: $local" }
catch { Write-TeamLog 'researcher-feed' "NOT delivered: $($_.Exception.Message)"; Write-Output "not delivered: $($_.Exception.Message)"; exit 1 }
