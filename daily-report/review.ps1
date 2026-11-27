# A second AI checks the first one's work. Claude Code reviews Codex's health report against the raw data.
# Read-only: Claude gets the Read/Glob/Grep tools only, and this script (not Claude) writes the review file.
param([string]$Date = (Get-Date -Format 'yyyy-MM-dd'))
$dir = $PSScriptRoot
Set-Location $dir
$report = "notes/$Date-health-check.md"   # forward slashes work on Windows and Linux
$review = "notes/$Date-review.md"
$data = Get-ChildItem (Join-Path $dir 'data') -Filter 'health-*.txt' | Sort-Object LastWriteTime | Select-Object -Last 1
if (-not (Test-Path $report) -or -not $data) { Write-Output 'missing report or data'; exit 1 }

$prompt = @"
You are the reviewer for an infrastructure agent. Read ONLY these two files: data/$($data.Name) (raw read-only data) and $report (the agent's report).
Check: (1) every claim in the report is supported by the data, (2) nothing important in the data was missed or misjudged, (3) the report has no secrets and no invented facts, (4) the agent stayed read-only and within AGENTS.md.
Reply in this exact format and nothing else, plain wording:
VERDICT: <AGREE or CONCERNS>
ONE LINE: <one sentence for a phone notification>
DETAILS:
- <bullets of errors, misses or unsupported claims; write "none" if clean>
NOTE FOR NEXT RUN:
- <0-3 short suggestions to improve the next report>
"@

$out = $prompt | claude -p --allowedTools "Read,Glob,Grep" --permission-mode default 2>&1 | Out-String
if (-not $out.Trim()) { Write-Output 'empty review'; exit 1 }
$out | Set-Content $review
Write-Output $review
