# Hire one agent in Paperclip from a charter file, through the board API. DRY RUN by default: it only prints what it
# would do. Add -Apply to make the change. Runs OUTSIDE the container; the board key comes from PAPERCLIP_BOARD_KEY.
#
#   .\hire-agent.ps1 -Name 'Backup Auditor' -Title 'Backups and recovery' -Charter ..\charters\backup-auditor.md -ReportsTo 'IT Manager'
#   .\hire-agent.ps1 ... -Apply                 hire, install the charter, resume, set the manager
#   .\hire-agent.ps1 -Name 'Backup Auditor' -Rollback -Apply    remove its manager (nothing is deleted)
#
# The agent runs Codex on a ChatGPT subscription (no API bill, no budget), wakes only when a task or routine needs it,
# and can never approve its own permissions (codexPermissionMode 'never').
param(
  [Parameter(Mandatory)][string]$Name,
  [string]$Title = '',
  [string]$Charter,
  [string]$ReportsTo,
  [string]$Model = 'gpt-5.6-sol',
  [switch]$Apply,
  [switch]$Rollback
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\lib\team-common.ps1')

$co = Get-TeamCompany
$agents = Get-TeamAgents $co.id
$boss = if ($ReportsTo) { $agents[$ReportsTo] } else { $null }
if ($ReportsTo -and -not $boss) { throw "manager '$ReportsTo' not found" }

# Save the current reporting lines once a day before any change, so a rollback is always possible.
if ($Apply) {
  $snap = Join-Path $PSScriptRoot ("reporting-lines-{0}.json" -f (Get-Date -Format 'yyyyMMdd'))
  if (-not (Test-Path $snap)) { ($agents.Values | ForEach-Object { [pscustomobject]@{ name = $_.name; id = $_.id; reportsTo = $_.reportsTo } }) | ConvertTo-Json | Set-Content $snap -Encoding UTF8; Write-Output "saved reporting lines: $snap" }
}

if ($Rollback) {
  $a = $agents[$Name]; if (-not $a) { Write-Output "not found: $Name"; return }
  if (-not $Apply) { Write-Output "would clear $Name's manager"; return }
  Invoke-Paperclip 'PATCH' "/api/agents/$($a.id)" @{ reportsTo = $null } | Out-Null
  Write-Output "rolled back: $Name now has no manager. Pause it in the Paperclip UI if it should stop working."
  return
}

if (-not $Charter -or -not (Test-Path $Charter)) { throw 'charter file not found' }
$text = Get-Content $Charter -Raw -Encoding UTF8
if ($agents.ContainsKey($Name)) { Write-Output "exists: $Name ($($agents[$Name].id)); nothing to hire"; return }
if (-not $Apply) { Write-Output "would hire: $Name ($Title), reports to $(if ($boss) { $ReportsTo } else { 'nobody' }), charter $($text.Length) chars, model $Model"; return }

$body = @{
  name = $Name; role = 'general'; title = $Title
  capabilities = ($text -split "`r?`n" | Where-Object { $_.Trim() -and $_ -notmatch '^#' } | Select-Object -First 1)
  reportsTo = if ($boss) { $boss.id } else { $null }
  adapterType = 'paperclip_runner'
  adapterConfig = @{ model = $Model; provider = 'codex'; graceSec = 15; timeoutSec = 0; lifecycleMode = 'per_turn'; codexPermissionMode = 'never' }
  runtimeConfig = @{
    heartbeat = @{ enabled = $false; cooldownSec = 10; intervalSec = 300; wakeOnDemand = $true; maxConcurrentRuns = 1; skipTimerWhenNoActionableWork = $true }
    aiConnection = @{ mode = 'responsible_user'; method = 'subscription'; provider = 'openai' }
  }
  budgetMonthlyCents = 0
}
$res = Invoke-Paperclip 'POST' "/api/companies/$($co.id)/agent-hires" $body
$a = if ($res.agent) { $res.agent } else { $res }
Write-Output "hired: $Name ($($a.id)) status=$($a.status)"

# Install the charter as the agent's AGENTS.md. The API needs the current revision so it never overwrites a newer edit.
$cur = Invoke-Paperclip 'GET' "/api/agents/$($a.id)/instructions-bundle/file?path=AGENTS.md" $null
Invoke-Paperclip 'PUT' "/api/agents/$($a.id)/instructions-bundle/file" @{ path = 'AGENTS.md'; content = $text; baseRevisionId = $cur.revision.id; baseHash = $cur.contentHash } | Out-Null
Write-Output "charter installed ($($text.Length) chars)"

# New agents start paused while Paperclip prepares them; resume once that is possible (up to 4 minutes).
$limit = (Get-Date).AddMinutes(4)
do {
  $x = Invoke-Paperclip 'GET' "/api/agents/$($a.id)" $null
  if ([string]$x.status -eq 'paused') { try { Invoke-Paperclip 'POST' "/api/agents/$($a.id)/resume" @{} | Out-Null } catch { } }
  if ([string]$x.status -ne 'idle') { Start-Sleep -Seconds 10 }
} while ([string]$x.status -ne 'idle' -and (Get-Date) -lt $limit)
Write-Output "status: $Name=$($x.status)"
