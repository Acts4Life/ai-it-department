# Brief: daily health check (analysis only)

Do NOT use SSH or the network. A collector script has already gathered the data.

1. Read the newest file in `data/` (named `health-<timestamp>.txt`).
2. Assess each host section: uptime and load, memory and swap pressure, disk usage, every container (flag any not Up or not healthy).
   For the Proxmox sections: node CPU and memory, every guest (flag any VM or container not running), storage use.
   "CHECK FAILED" means a host could not be reached: report that as a problem.
3. Note anything unusual or worth the owner's attention (swap use, low free memory, a container with a much shorter uptime than the others, an unfamiliar container name). Say what is normal too.
4. Write the report to `notes/<today>-health-check.md` using the format in AGENTS.md. Quote the data file name and collection time in the Summary.
