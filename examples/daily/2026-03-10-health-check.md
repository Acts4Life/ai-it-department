# Health check 2026-03-10

## Summary
Data file `health-20260310-0700.txt`, collected 2026-03-10 07:00. Both hosts are up and every container is running; the one item to watch is memory on app-server.

## Findings
| Area | app-server | vm-host |
|---|---|---|
| Uptime | 23 days, load 0.84 | 41 days, load 0.22 |
| Memory | 5.1 of 7.6 GB used, 2.3 GB available | 15.2 of 23.4 GB used |
| Swap | 1.1 of 4.0 GB used | none used |
| Disk | 10% used | root 14%, VM storage 17% |
| Containers / guests | 4 of 4 Up | 1 VM running |

## Problems
- None broken. app-server is using swap (1.1 GB) with only 2.3 GB of memory available; normal for this box, but it leaves little headroom if another container is added.

## Recommendations for the owner
- Before adding new services to app-server, consider placing them on the automation VM, which has spare memory.

## What you could not check
- Container health checks (the data shows Up, not healthy/unhealthy), firewall, NAS pools, Wi-Fi.
