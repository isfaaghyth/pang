# ippang

**ippang** is a self-hosted, agentic software-engineering system.
You describe a project in a note or over Telegram; an AI agent picks it up, confirms the platform with you, scaffolds a real codebase under `projects/`, and provisions infrastructure and ingress routes automatically.
It is built to run alongside a personal `ghiath` assistant instance without touching it.

The design philosophy:

- **A local Obsidian vault is the cognitive core** - vendor-agnostic, plain Markdown, synced to every device. Your projects, decisions and task logs live there, not in a SaaS.
- **KeiRouter is the one LLM gateway** - swap models and providers in one place; the agents never hold provider keys.
- **hermes-agent is the orchestration layer** - a long-lived `engineer` agent that spawns per-project build agents.
- **Android/KMP and Astro first** - ships native Android/KMP apps and Astro web applications by default.
- **AST Knowledge Graphing with Graphify** - uses Graphify to extract codebase dependency graphs for architectural planning.
- **Token Optimization with RTK** - uses Rust Token Killer to compress terminal command outputs and save tokens.

---

## How it works

```mermaid
flowchart LR
    You[You: write a note or message Telegram<br/>status: backlog] -->|edit to in-progress| Vault[(Obsidian vault<br/>on disk)]
    Vault -->|LiveSync bridge| Couch[(CouchDB)] -->|syncs| Devices[Your phone / Mac]
    Vault -->|project-tick.py<br/>hermes cron, 60s| Tick{status<br/>changed?}
    Tick -->|backlog to in-progress| Engineer[engineer agent<br/>soul + platform skills]
    Engineer -->|confirm platform| You
    Engineer -->|new-project.sh + scaffold.sh| Proj[per-project agent<br/>eng-name]
    Proj --> Code[projects/name<br/>real codebase]
    Engineer -.KeiRouter.-> LLM[(LLM providers)]
```

The trigger is monitored via `project-tick.py` state machine watching vault status and dispatching one-shot execution jobs to builder agents.

---

## Requirements

| For a local trial (Mac/Linux) | For a server deploy |
| --- | --- |
| Docker (Desktop) | A VPS with Docker |
| hermes-agent on your PATH | hermes on the host |
| An Anthropic or OpenRouter key (or a KeiRouter instance) | KeiRouter + a domain |
| JDK 17 + Android SDK (for Android builds) | — |

---

## Quick start (local trial)

Stand up the whole stack on your machine and run the loop.

```bash
# The instance lives at ~/ippang (scripts assume this path).
git clone <this-repo> ~/ippang
cd ~/ippang/_instance

# 1. Bring up the local stack (CouchDB, Qdrant, ntfy, KeiRouter, LiveSync bridge, indexer, Hermes Dashboard)
./scripts/bootstrap-local.sh
```

`bootstrap-local.sh` is idempotent.
It generates a local `.env`, builds the containers, creates the vault, and configures the `engineer` profile.

---

## Workspace & Project Scaling Layout

All generated codebases live under the `projects/` directory (`projects/{{appname}}`).

1. **Single Platform App** (e.g. standalone Android/KMP app or backend service):
   - `projects/{{appname}}/`

2. **Multiple Services & Platforms** (Full-Stack System):
   - `projects/{{appname}}/app` (Android / KMP mobile project)
   - `projects/{{appname}}/backend` (Endpoint service)
   - `projects/{{appname}}/fe/user` (User facing web page - Astro default)
   - `projects/{{appname}}/fe/admin` (Admin facing web page - Astro default)

---

## Ingress Architecture & Path-Based Routing

Deployments use path-based routing under single base subdomains.
Configure your DNS records once; new projects route automatically without per-project DNS creation or SSL delays.

| Resource Type | Domain & Path Pattern | Example |
| --- | --- | --- |
| **Backend APIs** | `https://endpoint.projects.ghiath.id/{{appname}}` | `https://endpoint.projects.ghiath.id/noteapp/v1` |
| **Admin Dashboards** | `https://admin.projects.ghiath.id/{{appname}}` | `https://admin.projects.ghiath.id/noteapp` |
| **User Web Pages** | `https://projects.ghiath.id/{{appname}}` | `https://projects.ghiath.id/noteapp` |
| **Hermes Dashboard** | `https://dash.ghiath.id` | Web UI on port 9119 |

---

## Codebase Analysis & Token Optimization

1. **Graphify (AST Knowledge Graph)**:
   - Run `./_instance/scripts/graphify-repo.sh <target_dir>` to parse code ASTs into deterministic knowledge graphs.
   - Helps agents inspect call hierarchies, class dependencies, and blast radius before refactoring.

2. **RTK (Rust Token Killer)**:
   - Automatically wraps build logs (`rtk ./gradlew build`, `rtk npm test`) to compress terminal logs and save LLM context tokens.

---

## Local Services Summary

| Service | URL | Notes |
| --- | --- | --- |
| KeiRouter | <http://localhost:20180> | LLM gateway UI. |
| CouchDB | <http://localhost:5985/_utils/> | Backs the Obsidian vault sync. |
| Qdrant | <http://localhost:6335/dashboard> | Vector store dashboard over vault notes. |
| Hermes Web Dashboard | <http://localhost:9119> | Hermes Agent Web UI (or `dash.ghiath.id` / `hermes.work.ghiath.id`). |
| ntfy | <http://localhost:8081> | Push notification server. |

---

## Project Structure

```
projects/                # Centralized directory for all generated app codebases
_instance/
  scripts/
    bootstrap-local.sh   # Local trial bringup
    provision.sh         # Server deployment
    new-project.sh       # Project initialization
    scaffold.sh          # Starter app generator (Android/KMP/Astro/Backend)
    graphify-repo.sh     # Graphify AST knowledge graph generator
    cloudflare-route.sh  # Path-based ingress route manager
    project-tick.py      # Vault status watcher trigger
  skills/                # Categorized platform skills (android, web, backend, lifecycle)
  souls/                 # Agent soul personas (engineer, assistant, qa, security, infra)
  caddy/                 # Reverse proxy ingress configuration
```

---

## Credits

Built on hermes-agent, KeiRouter, Obsidian Self-hosted LiveSync, CouchDB, Qdrant, and Graphify.

MIT licensed.
