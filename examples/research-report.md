To the IT Manager:
WATCH
Lane: Servers, containers, storage and backups (Wednesday)

Scorecard (only what changed or needs a decision):
- Home Assistant: runs 2026.3.0 (feed), latest 2026.3.2 (bug fixes). Upgrade worth it: yes, low risk.
- n8n: runs 1.80 (feed), latest 1.82. Upgrade worth it: plan it (one breaking change in a node we do not use).
- TrueNAS: not in feed. Do not guess.

1. [CHANGE REQUEST] Home Assistant 2026.3.2 (from Run 1)
What: patch release, fixes for Matter reconnects and the energy dashboard. Current 2026.3.0 from the feed.
Fit: Matter devices dropped twice last week per host.md section 5.
Cost/Effort/Risk: free / low / low. Rollback: pin the previous image tag.
Source: official release notes (link). Next step: read-only version check, then update in a quiet hour.

2. [FEATURE TIP] Proxmox: scheduled backup verification (from Run 2)
What: the backup job can verify each backup after it runs. Already installed, switched off.
Fit: the Backup Auditor shows "restore tested: unknown" for the automation VM.
Try in 15 minutes: Datacenter > Backup > edit job > enable verify. Undo: untick it.
Source: official docs (link).

ideas.md: added 1, still open 3, declined 0.
