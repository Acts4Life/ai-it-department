WATCH
- Researcher's report reviewed (2 briefs).
- Brief 1, Home Assistant 2026.3.2: ACCEPT. host.md section 2 confirms 2026.3.0 installed; section 5 shows two Matter disconnect events this week, which matches the fix.
- Brief 2, Proxmox backup verification: ACCEPT. Low risk, reversible, closes a gap the Backup Auditor already flagged.
- First read-only check for the owner: `docker exec homeassistant python3 -c "import homeassistant.const as c; print(c.__version__)"`.
- Nothing else changed since yesterday's note.

Suggested briefs
- Update Home Assistant to 2026.3.2 in a quiet hour (risk low).
- Turn on Proxmox backup verification for the automation VM (risk low).
