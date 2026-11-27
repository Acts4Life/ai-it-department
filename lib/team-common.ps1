# Shared helpers for the feed, handoff and hiring scripts. Dot-source this file.
# Everything here runs OUTSIDE the Paperclip container, on the machine that has normal access to your systems.
# The agents never get this access: they only receive the redacted files these scripts produce.

$script:Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$script:LogFile = Join-Path $script:Root 'logs\team.log'

function Write-TeamLog([string]$Source, [string]$Message) {
  New-Item -ItemType Directory -Force (Split-Path -Parent $script:LogFile) | Out-Null
  "{0}  {1}: {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Source, $Message | Add-Content $script:LogFile
}

function Get-TeamConfig {
  $p = Join-Path $script:Root 'config.json'
  if (-not (Test-Path $p)) { $p = Join-Path $script:Root 'config.example.json' }
  return (Get-Content $p -Raw | ConvertFrom-Json)
}

# --- Redaction -------------------------------------------------------------------------------------------
# Step 1: hide the value after anything that looks like a credential label, and any long random-looking string.
function Protect-Text([string]$Text) {
  if (-not $Text) { return $Text }
  # Bearer first: otherwise "Authorization: Bearer abc" would hide only the word "Bearer" and leave the token.
  $t = [regex]::Replace($Text, '(?i)bearer\s+\S+', 'Bearer <redacted>')
  $t = [regex]::Replace($t, '(?i)((?:api[_-]?key|token|secret|password|passwd|authorization)["'':= ]+)(?!Bearer <redacted>)\S+', '$1<redacted>')
  $t = [regex]::Replace($t, '\b[A-Za-z0-9_\-]{40,}\b', '<redacted-long-string>')
  return $t
}

# Step 2: the gate. Returns $true only if nothing secret-looking is left. Callers must refuse to deliver on $false.
# Redaction markers count as a failure on purpose: it means the source produced something that needed hiding,
# so a human should look before an agent ever sees it.
function Test-SecretFree([string]$Text) {
  return -not ($Text -match '(?i)eyJ[A-Za-z0-9_\-]{20,}|<redacted-long-string>|password\s*[:=]\s*\S+|BEGIN [A-Z ]*PRIVATE KEY|\bsk-[A-Za-z0-9]{20,}|\bpcp_[A-Za-z0-9]+')
}

# Plain ASCII punctuation for anything that goes to an agent, a phone or a task.
function ConvertTo-PlainText([string]$Text) {
  return ([string]$Text) -replace '[–—]', '-' -replace '[‘’]', "'" -replace '[“”]', '"'
}

# --- Remote reads -------------------------------------------------------------------------------------------
# Runs a fixed, read-only bash script on a Linux host. The script travels base64-encoded inside one ssh command and
# runs with stdin on /dev/null, so nothing inside it can swallow the rest of the script and nothing is written on the host.
function Invoke-HostScript([string]$SshHost, [string]$Script) {
  $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($Script -replace "`r", '')))
  $o = (& ssh -o BatchMode=yes -o ConnectTimeout=12 $SshHost "bash <(echo $b64 | base64 -d) </dev/null" 2>&1 | Out-String)
  return (Protect-Text $o.Trim())
}

function Test-SshFailure([string]$Output) {
  return ($Output -match 'Host key verification failed|Permission denied|Connection (timed out|refused)|Could not resolve')
}

# --- Paperclip API (board key from the environment, never printed) ---------------------------------------------
function Get-BoardKey {
  $k = $env:PAPERCLIP_BOARD_KEY
  if (-not $k) { throw 'PAPERCLIP_BOARD_KEY is not set' }
  return $k.Trim()
}

function Invoke-Paperclip([string]$Method, [string]$Path, $Body) {
  $cfg = Get-TeamConfig
  $p = @{ Method = $Method; Uri = "$($cfg.paperclip.url)$Path"; Headers = @{ Authorization = "Bearer $(Get-BoardKey)" }; TimeoutSec = 30; UseBasicParsing = $true }
  if ($null -ne $Body) {
    $p.Body = [Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Depth 10 -Compress))
    $p.ContentType = 'application/json; charset=utf-8'
  }
  Invoke-RestMethod @p
}

# List endpoints may return a bare array or an object holding one.
function ConvertTo-List($r) {
  if ($null -eq $r) { return @() }
  if ($r -is [System.Array]) { return $r }
  foreach ($n in 'items', 'data', 'issues', 'agents', 'comments', 'companies') {
    if ($r.PSObject.Properties.Name -contains $n) { return @($r.$n) }
  }
  return @($r)
}

function Test-PaperclipHealthy {
  $cfg = Get-TeamConfig
  try { return ((Invoke-RestMethod -Uri "$($cfg.paperclip.url)/api/health" -TimeoutSec 8 -UseBasicParsing).status -eq 'ok') } catch { return $false }
}

function Get-TeamCompany {
  $cfg = Get-TeamConfig
  $cs = ConvertTo-List (Invoke-Paperclip 'GET' '/api/companies' $null)
  $c = $cs | Where-Object { $_.name -eq $cfg.paperclip.company_name } | Select-Object -First 1
  if (-not $c) { $c = $cs | Select-Object -First 1 }
  return $c
}

# Agent display name -> agent object
function Get-TeamAgents([string]$CompanyId) {
  $map = @{}
  foreach ($a in (ConvertTo-List (Invoke-Paperclip 'GET' "/api/companies/$CompanyId/agents" $null))) { $map[[string]$a.name] = $a }
  return $map
}

# --- Delivery into an agent's folder ---------------------------------------------------------------------------
# Paperclip restores <instance>/companies/<company>/agents/<agent>/instructions/ as $AGENT_HOME on every run, so a file
# copied to instructions/data/ is visible to the agent as $AGENT_HOME/data/<name> without giving it any access.
function Send-AgentDataFile([string]$LocalFile, [string]$AgentName, [string]$TargetName) {
  $cfg = Get-TeamConfig
  $c = $cfg.paperclip.container
  $state = docker inspect -f '{{.State.Running}}' $c 2>&1
  if ("$state" -ne 'true') { throw "container $c is not running" }
  $co = Get-TeamCompany
  $agent = (Get-TeamAgents $co.id)[$AgentName]
  if (-not $agent) { throw "agent '$AgentName' not found" }
  $dest = "$($cfg.paperclip.instance_path)/companies/$($co.id)/agents/$($agent.id)/instructions/data"
  docker exec $c mkdir -p $dest | Out-Null
  docker cp $LocalFile "${c}:$dest/$TargetName" | Out-Null
  docker exec $c chown -R node:node $dest | Out-Null
  return "$dest/$TargetName"
}
