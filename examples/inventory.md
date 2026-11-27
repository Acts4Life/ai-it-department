# Inventory (fictional example for the Researcher's charter; no secrets)

## 1. Compute and hosts
| Host | Hardware / OS | Role |
|------|---------------|------|
| workstation (192.0.2.44) | 6-core desktop, 32 GB RAM, 12 GB GPU, Windows 11 | Main PC; runs Paperclip in Podman; scheduled scripts |
| app-server (192.0.2.10) | Small form factor PC, 4 threads, 8 GB RAM, 500 GB HDD, Debian 12 | 24/7 Docker host: Home Assistant, n8n, Matter server, status dashboard |
| vm-host (192.0.2.60) | Older workstation, 12 threads, 24 GB RAM, Proxmox VE | Always-on VMs for automation jobs |
| nas (198.51.100.10) | TrueNAS SCALE VM, ZFS mirror | File shares, Nextcloud |

## 2. Network and security
Business-class firewall with two access points and a managed switch. VLANs: management, lab/NAS, isolated office, home Wi-Fi. Tailscale for remote access.

## 3. Smart home
Home Assistant in Docker. Matter, Hue, WiZ, Google speakers, a robot vacuum, motion sensors, a door lock.

## 4. Automation and AI
n8n, Paperclip (this AI team, on Codex with a ChatGPT subscription), Claude Code, local models with Ollama on the workstation GPU.

## 5. Productivity
Notion, Google Workspace, Microsoft 365, Telegram for alerts.

## Known pain points
- The app-server is the weakest link: little RAM, spinning disk, hosts almost everything.
- Budget is low: free and open source first.
