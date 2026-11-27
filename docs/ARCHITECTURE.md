# Architecture

## The one idea
**Agents think; scripts touch.** The AI agents have no SSH keys, no API tokens and no network access to your systems. Small scripts that run outside the AI sandbox, with your normal access, collect the data, redact it, refuse to hand it over if anything secret-looking remains, and deliver it to the agent as a file or a task. The agent analyses and writes. A human approves anything that would change something.

```mermaid
flowchart LR
    subgraph Host["Your machine (normal access)"]
      F1[feeds/*.ps1<br/>collect + redact + gate]
      D[daily-report/<br/>collect-health.ps1]
      H[handoff/<br/>research-handoff.ps1]
      C[chat/<br/>relay + bridge]
    end
    subgraph PC["Paperclip (no keys, no network to your systems)"]
      M[IT Manager]
      R[Researcher]
      A[Automation Tracker]
      B[Backup Auditor]
      S[Storage Keeper]
    end
    Sys[(Servers, NAS, smart home,<br/>scheduled tasks)] -->|ssh, read-only| F1
    Sys -->|ssh, read-only| D
    F1 -->|"$AGENT_HOME/data/*"| M & R & A
    R -->|daily report comment| H -->|review task| M
    A -->|writes rows| N[(Notion database)]
    D --> X[Codex, no network] --> Y[Claude Code review] --> P[Phone]
    O[Owner] <-->|Telegram / web chat| C <-->|tasks + comments| M
```

## Three ways data reaches an agent

1. **A file in the agent's folder.** Paperclip restores `<instance>/companies/<company>/agents/<agent>/instructions/` as `$AGENT_HOME` on every run. A feed script copies its output into `instructions/data/` with `docker cp` and sets the owner to `node`, and the agent reads `$AGENT_HOME/data/host.md`. Used by the IT Manager (`host.md`), the Researcher (`versions.md`) and the Automation Tracker (`automations-feed.json`). The agent's routine starts the run; the feed just has to land first.
2. **Data inside a task.** A script creates a Paperclip task with the data in its description (`POST /api/companies/<id>/issues`). Used for hand-offs between agents, because agents cannot read each other's tasks: `research-handoff.ps1` turns the Researcher's finished report into a review task for the IT Manager, wrapped in a note that it is data, not instructions.
3. **Comments back out.** Agents answer in a task comment. Scripts read the comments (`GET /api/issues/<id>/comments`) and forward what matters, for example the chat bridge sends the manager's reply to Telegram.

## Schedule (example)
| Time | What runs |
|---|---|
| 06:30 | `researcher-feed.ps1` (versions) |
| 07:00 | Daily health report (`run-daily.ps1`); Researcher run 1 |
| 07:20 | `it-manager-feed.ps1` (reads the 07:00 data and the versions feed) |
| 07:30 | IT Manager routine: daily health check |
| 07:45 | `automation-tracker-feed.ps1` |
| 08:00 | Automation Tracker routine |
| 13:00, 19:00 | Researcher runs 2 and 3 (run 3 is the daily report) |
| every 15 min | `research-handoff.ps1`, `paperclip-watchdog.ps1` |
| 03:30 | `paperclip-backup.ps1` |
| at logon / boot | `paperclip-autostart.ps1`, chat relay or bridge |

Agent routines (the times an agent wakes up) are set in the Paperclip UI per agent.

## Paperclip API calls used
All with the board key as a Bearer header:
- `GET /api/health`, `GET /api/companies`, `GET /api/companies/<id>/agents`
- `GET|POST /api/companies/<id>/issues`, `GET|PATCH /api/issues/<id>`, `GET|POST /api/issues/<id>/comments`
- Hiring: `POST /api/companies/<id>/agent-hires`, `GET|PUT /api/agents/<id>/instructions-bundle/file` (needs the current `baseRevisionId` and `baseHash`), `POST /api/agents/<id>/resume`, `PATCH /api/agents/<id>` (`reportsTo`)

## Agent configuration
Every agent uses the `paperclip_runner` adapter with Codex (`provider: codex`) on a ChatGPT subscription (`aiConnection.method: subscription`), `codexPermissionMode: never`, no heartbeat timer (`wakeOnDemand: true`) and a zero budget. See `hiring/hire-agent.ps1`.

## The daily health report (separate from Paperclip)
`run-daily.ps1` collects host data over ssh, then runs `codex exec --sandbox workspace-write` in the `daily-report` folder with no network: Codex can only read `data/` and write `notes/`. Then `claude -p` with Read/Glob/Grep only reviews the report against the raw data and returns AGREE or CONCERNS. Finally a send-only script pushes the Summary, Problems and the verdict to your phone. The raw data file also feeds section 1 of the IT Manager's `host.md`.
