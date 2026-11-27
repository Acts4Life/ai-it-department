# Daily health report: collect data, have Codex write the report with NO network, have Claude Code review it,
# send a short summary to your phone. Only this script and its helpers touch SSH and the phone; Codex only reads files.
# Schedule it at 07:00 (see systemd/ or use Windows Task Scheduler). Runs on Windows or Linux with PowerShell 7.
$dir = $PSScriptRoot
Set-Location $dir
$today = Get-Date -Format 'yyyy-MM-dd'
$report = Join-Path $dir "notes/$today-health-check.md"
$log = Join-Path $dir 'run.log'
function Log($m) { "{0} {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m | Add-Content $log }

Log 'start'
$dataFile = & (Join-Path $dir 'collect-health.ps1') | Select-Object -Last 1
if (-not $dataFile -or -not (Test-Path $dataFile) -or (Select-String -Path $dataFile -Pattern 'Host key verification failed|Permission denied|Connection (timed out|refused)' -Quiet)) {
  Log 'collector failed'
  & (Join-Path $dir 'send-alert.ps1') -Text "Health check: could not collect data from the server (SSH problem). Nothing was changed." | Out-Null
  exit 1
}

# Codex reads data/ and writes notes/ inside this folder only. No network, no SSH, no secrets.
Remove-Item $report -ErrorAction SilentlyContinue
codex exec --sandbox workspace-write --skip-git-repo-check "Follow briefs/health-check.md" *> $null
if (-not (Test-Path $report)) {
  Log 'codex produced no report'
  & (Join-Path $dir 'send-alert.ps1') -Text "Health check: data was collected but Codex did not write a report. Check run.log." | Out-Null
  exit 1
}

# Phone message = the report's Summary and Problems sections, plus the reviewer's one-line verdict.
$text = Get-Content $report -Raw
$summary = [regex]::Match($text, '(?s)## Summary\s*(.*?)(?=\r?\n## )').Groups[1].Value.Trim()
$problems = [regex]::Match($text, '(?s)## Problems\s*(.*?)(?=\r?\n## )').Groups[1].Value.Trim()
$reviewLine = 'Review: not run'
$reviewFile = & (Join-Path $dir 'review.ps1') -Date $today | Select-Object -Last 1
if ($reviewFile -and (Test-Path $reviewFile)) {
  $rt = Get-Content $reviewFile -Raw
  $v = [regex]::Match($rt, 'VERDICT:\s*(\w+)').Groups[1].Value
  $one = [regex]::Match($rt, 'ONE LINE:\s*(.+)').Groups[1].Value.Trim()
  if ($v) { $reviewLine = "Reviewer: $v. $one" }
  Log "review: $v"
} else { Log 'review failed' }
$msg = "Health check ($today)`n`n$summary`n`nProblems:`n$problems`n`n$reviewLine`n`nFull report: daily-report/notes/$today-health-check.md"
$res = & (Join-Path $dir 'send-alert.ps1') -Text $msg
Log "done; alert: $res"
