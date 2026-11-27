# Read-only collector for the daily health report. Runs OUTSIDE the Codex sandbox with your normal SSH access.
# Only the fixed commands listed in config.json (hosts[].checks) are run. Output goes to data/health-<timestamp>.txt
# with secrets redacted. A host marked "optional" that fails is recorded as CHECK FAILED and never fails the run.
# Optional: a read-only Proxmox API token (PVEAuditor) from PROXMOX_TOKEN_ID / PROXMOX_TOKEN_SECRET adds node, guest
# and storage status. The token is read from the environment and never written out.
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot '..\lib\team-common.ps1')
$cfg = Get-TeamConfig
$data = Join-Path $PSScriptRoot 'data'
New-Item -ItemType Directory -Force $data | Out-Null
$out = Join-Path $data ("health-{0}.txt" -f (Get-Date -Format 'yyyyMMdd-HHmm'))

"collected: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')" | Set-Content $out
foreach ($h in $cfg.hosts) {
  foreach ($c in $h.checks.PSObject.Properties) {
    "`n=== $($h.name) $($c.Name) ===" | Add-Content $out
    $res = & ssh -o BatchMode=yes -o ConnectTimeout=10 $h.ssh $c.Value 2>&1 | Out-String
    if ($h.optional -and (Test-SshFailure $res)) { $res = "$($h.name.ToUpper()) SSH CHECK FAILED (host unreachable or login problem)" }
    (Protect-Text $res) | Add-Content $out
  }
}

if ($env:PROXMOX_TOKEN_ID -and $env:PROXMOX_TOKEN_SECRET) {
  try {
    $hdr = @{ Authorization = "PVEAPIToken=$($env:PROXMOX_TOKEN_ID)=$($env:PROXMOX_TOKEN_SECRET)" }
    $api = $cfg.proxmox.url; $node = $cfg.proxmox.node
    # -SkipHeaderValidation is needed because the PVEAPIToken header contains '=' and '!'.
    function Get-Pve($p) { (Invoke-RestMethod -Uri "$api$p" -Headers $hdr -SkipHeaderValidation -SkipCertificateCheck -TimeoutSec 10).data }
    $st = Get-Pve "/nodes/$node/status"
    "`n=== $node proxmox node ===" | Add-Content $out
    ("pve {0}; cpu {1:P0} of {2} threads; memory {3:N1}/{4:N1} GB; root disk {5:N1}/{6:N1} GB; uptime {7:N1} days; load {8}" -f `
      $st.pveversion, $st.cpu, $st.cpuinfo.cpus, ($st.memory.used / 1GB), ($st.memory.total / 1GB), ($st.rootfs.used / 1GB), ($st.rootfs.total / 1GB), ($st.uptime / 86400), ($st.loadavg -join ' ')) | Add-Content $out
    "`n=== $node guests ===" | Add-Content $out
    $g = @(Get-Pve "/nodes/$node/qemu" | ForEach-Object { "vm $($_.vmid) $($_.name) $($_.status) mem $([math]::Round($_.mem/1GB,1))/$([math]::Round($_.maxmem/1GB,1)) GB" }) +
         @(Get-Pve "/nodes/$node/lxc" | ForEach-Object { "ct $($_.vmid) $($_.name) $($_.status) mem $([math]::Round($_.mem/1GB,1))/$([math]::Round($_.maxmem/1GB,1)) GB" })
    $(if ($g.Count) { $g -join "`n" } else { 'none' }) | Add-Content $out
    "`n=== $node storage ===" | Add-Content $out
    (Get-Pve "/nodes/$node/storage" | ForEach-Object { "{0} ({1}) {2:N1}/{3:N1} GB used, active={4}" -f $_.storage, $_.type, ($_.used / 1GB), ($_.total / 1GB), $_.active }) -join "`n" | Add-Content $out
  } catch {
    "`n=== proxmox api ===`nPROXMOX API CHECK FAILED ($($_.Exception.GetType().Name))" | Add-Content $out
  }
}
Write-Output $out
