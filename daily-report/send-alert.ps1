# Send-only alert to your phone. Tries ntfy first (self-hosted push), then Telegram as the fallback.
# Settings come from environment variables: NTFY_URL, NTFY_TOPIC, TELEGRAM_BOT_TOKEN, TELEGRAM_CHAT_ID.
# Never prints them: error text from a failed request can contain the URL with the token, so it is not echoed.
# Usage: .\send-alert.ps1 -Text "message" [-Title "Health check"]
param([Parameter(Mandatory)][string]$Text, [string]$Title = 'IT department')
$t = ($Text -replace '[–—]', '-')

if ($env:NTFY_URL -and $env:NTFY_TOPIC) {
  try {
    $body = if ($t.Length -gt 3500) { $t.Substring(0, 3500) } else { $t }
    Invoke-RestMethod -Method Post -Uri "$($env:NTFY_URL.TrimEnd('/'))/$($env:NTFY_TOPIC)" -Body ([Text.Encoding]::UTF8.GetBytes($body)) -Headers @{ Title = $Title } -TimeoutSec 10 -UseBasicParsing | Out-Null
    'sent via ntfy'; exit 0
  } catch { }   # fall through to Telegram
}

if (-not $env:TELEGRAM_BOT_TOKEN -or -not $env:TELEGRAM_CHAT_ID) { 'no alert channel configured'; exit 1 }
if ($t.Length -gt 4000) { $t = $t.Substring(0, 4000) }
try {
  $r = Invoke-RestMethod -Method Post -Uri "https://api.telegram.org/bot$($env:TELEGRAM_BOT_TOKEN)/sendMessage" -Body @{ chat_id = $env:TELEGRAM_CHAT_ID; text = $t }
  if ($r.ok) { 'sent via telegram' } else { 'telegram returned ok=false' }
} catch {
  "send failed (HTTP status: $($_.Exception.Response.StatusCode.value__))"
  exit 1
}
