# ippang

**ippang** is a self-hosted, agentic software-engineering system. You describe a
project in a note; an AI agent picks it up, confirms the platform with you,
scaffolds a real codebase, and (as the integrations come online) provisions
infra and deploys a preview. It is built to run **alongside** a personal
[`ghiath`](#relationship-to-ghiath) assistant instance without touching it.

The design philosophy:

- **A local Obsidian vault is the cognitive core** — vendor-agnostic, plain
  Markdown, synced to every device. Your projects, decisions and task logs live
  there, not in a SaaS.
- **[KeiRouter](https://github.com/mydisha/keirouter) is the one LLM gateway** —
  swap models/providers in one place; the agents never hold provider keys.
- **[hermes-agent](https://hermes-agent.nousresearch.com) is the orchestration
  layer** — a long-lived `engineer` agent that spawns per-project build agents.
- **Android/Kotlin first** — the engineer ships native Android and Kotlin
  Multiplatform apps by default, with a bundled `android-dev` skill.

> **Status:** the local trial and the full agent loop work today; the Android
> hello-world below is verified (it builds a real APK). Cloud infra provisioning
> (Supabase/Railway/Cloudflare) is scaffolded but stubbed — see
> [What works today](#what-works-today). This is a personal project shared for
> people who want to build something similar; expect to get your hands dirty.

---

## How it works

```mermaid
flowchart LR
    You[You: write a note<br/>status: backlog] -->|edit to in-progress| Vault[(Obsidian vault<br/>on disk)]
    Vault -->|LiveSync bridge| Couch[(CouchDB)] -->|syncs| Devices[Your phone / Mac]
    Vault -->|project-tick.py<br/>hermes cron, 60s| Tick{status<br/>changed?}
    Tick -->|backlog to in-progress| Engineer[engineer agent<br/>soul + android-dev skill]
    Engineer -->|confirm platform| You
    Engineer -->|new-project.sh + scaffold.sh| Proj[per-project agent<br/>eng-name]
    Proj --> Code[~/ippang/name<br/>real codebase]
    Engineer -.KeiRouter.-> LLM[(LLM providers)]
```

The trigger is **not** a webhook — hermes agents have no HTTP endpoint (their
gateway is a Telegram poller). A `hermes cron` tick watches the vault and spawns
the agent with a one-shot `hermes -p engineer -z "<brief>"`.

---

## Requirements

| For a local trial (Mac/Linux)                                           | For a server deploy  |
| ----------------------------------------------------------------------- | -------------------- |
| Docker (Desktop)                                                        | A VPS with Docker    |
| [hermes-agent](https://hermes-agent.nousresearch.com) on your PATH      | hermes on the host   |
| An Anthropic **or** OpenRouter key (or a KeiRouter instance)            | KeiRouter + a domain |
| JDK 17 + Android SDK (for Android builds; Android Studio provides both) | —                    |

---

## Quick start (local trial)

Stand up the whole stack on your machine and run the loop before touching a
server.

```bash
# The instance lives at ~/ippang (scripts assume this path).
git clone <this-repo> ~/ippang
cd ~/ippang/_instance

# 1. Bring up the local stack (CouchDB, Qdrant, ntfy, KeiRouter,
#    LiveSync bridge, indexer) and configure the engineer agent.
./scripts/bootstrap-local.sh
```

`bootstrap-local.sh` is idempotent. It generates a local `.env`, builds the
containers, creates the vault, and configures the `engineer` profile with its
soul + `android-dev` skill.

**Give the agent a model** — one of:

```bash
# A) Point straight at Anthropic (fastest):
hermes -p engineer config set model.provider anthropic
hermes -p engineer config set model.default  claude-opus-4-8
hermes -p engineer config set model.api_key  <your-anthropic-key>

# B) Or configure your local KeiRouter at http://localhost:20180
#    (add a provider key, create a virtual key) and keep the default wiring.
```

Verify it responds:

```bash
hermes -p engineer -z "reply with one word: ok"     # -> ok
```

### Local services

Every service binds **loopback only** — nothing is exposed to your network. Each
port is deliberately offset from the personal `ghiath` instance's so both stacks
can run side by side on one box.

| Service | URL | Credentials | Notes |
|---|---|---|---|
| KeiRouter | <http://localhost:20180> | password `keirouter` | LLM gateway UI. **Change the password on first login.** Add a provider key, then create a virtual key and paste it into `.env` as `KEIROUTER_VIRTUAL_KEY`. Only needed for option (B) above. |
| CouchDB | <http://localhost:5985/_utils/> | `admin` / `COUCHDB_PASSWORD` from `_instance/.env` | Fauxton admin UI. Backs the Obsidian vault sync; the `ippang` database is the engineering vault. Personal instance owns 5984. |
| Qdrant | <http://localhost:6335/dashboard> | none | Vector store dashboard. Collection `vault_project` is the semantic index over the vault, refreshed by the indexer every 30s. gRPC is on 6336. |
| ntfy | <http://localhost:8081> | none until you create a user | Push server. Starts **deny-all**; see below. Currently has no publisher — Telegram is the notification path. |
| hermes `engineer` | — | — | Port `8646` is reserved but **nothing listens on it**. The gateway is a Telegram long-poller and binds no socket, so there is no HTTP endpoint to curl. Per-project agents reserve 8650–8699 on the same nominal basis. |

Secrets live in `_instance/.env` (mode 600) and are generated by
`./scripts/gen-secrets.sh` — never copied from the personal instance. To read one:

```bash
grep COUCHDB_PASSWORD ~/ippang/_instance/.env
```

ntfy ships with no accounts, so publishing fails until you create one:

```bash
docker compose -f docker-compose.local.yml exec ntfy ntfy user add --role=admin ippang
docker compose -f docker-compose.local.yml exec ntfy ntfy token add ippang   # -> tk_..., paste into .env as NTFY_ENG_TOKEN
```

On the VPS these same services sit behind the shared Caddy at
`couch.work.ghiath.id` and `ntfy.work.ghiath.id`; the loopback ports stay
unchanged for SSH-tunnel admin. See `_instance/RUNBOOK.md`.

---

## Getting started — the agentic loop

A project is a folder with a `00-context.md` note. Its `status` frontmatter is
the source of truth; moving it `backlog → in-progress` triggers the engineer.

```bash
# Drive one iteration by hand (this is what the cron tick does every minute):
./scripts/try-local.sh myidea
```

`try-local.sh` writes a note, flips it to `in-progress`, and dispatches the
engineer. To automate it, register the tick:

```bash
./scripts/seed-cron.sh
hermes cron create '* * * * *' --no-agent --script project-tick.py \
    --deliver telegram --name ippang-projects
```

From then on, editing any `~/ippang/vault-project/<name>/00-context.md` to
`status: in-progress` dispatches the agent automatically.

---

## Hello, World — a real Android app in two commands

This is verified end-to-end: it produces a **buildable APK**.

```bash
# 1. Create the project (folder, vault subtree, isolated eng-helloworld agent).
./scripts/new-project.sh helloworld android

# 2. Scaffold a Jetpack Compose hello-world and generate the Gradle wrapper.
#    android/kmp are gated behind the mobile-cost checkpoint, hence the flag.
./scripts/scaffold.sh helloworld android --i-confirm-mobile-cost

# 3. Build it.
cd ~/ippang/helloworld
./gradlew assembleDebug
# -> BUILD SUCCESSFUL
# -> app/build/outputs/apk/debug/app-debug.apk
```

What you get:

```
~/ippang/helloworld/
├── settings.gradle.kts
├── build.gradle.kts
├── gradle/libs.versions.toml        # version catalog
├── gradle.properties                # JVM args tuned for a small box
├── gradlew                          # working wrapper
├── local.properties                 # sdk.dir (git-ignored)
└── app/
    ├── build.gradle.kts             # AGP 8.7 · Kotlin 2.0 · Compose · compileSdk 35
    └── src/main/
        ├── AndroidManifest.xml
        ├── java/id/ghiath/helloworld/MainActivity.kt   # a @Composable Greeting
        └── res/values/strings.xml
```

Install on a device (no emulator needed — connect a real phone over Wi-Fi):

```bash
adb connect <phone-ip>:5555
./gradlew installDebug
```

In the full loop, you don't type these commands: you confirm "Android" over
Telegram and the engineer runs them, delegating the real coding to the
`eng-helloworld` agent.

---

## Project structure

```
scripts/
  bootstrap-local.sh     # local trial: bring up the stack + engineer
  provision.sh           # server: provision the isolated instance
  new-project.sh         # create a project: dir, vault, isolated agent
  scaffold.sh            # generate a starter app (android/kmp/web)
  project-tick.py        # (hermes-cron/) the vault-watch trigger
  install-android-sdk.sh # one-time Android CLI toolchain (server)
  teardown-*.sh          # reversible teardown (project / instance)
  validate.sh · preflight.sh
skills/android-dev/      # the Android/KMP build skill (seeded into agents)
souls/                   # engineer + per-project agent personas
vault-project/_templates # note templates (context, architecture, task log…)
docker-compose.yml       # server stack (shares one Caddy + KeiRouter with ghiath)
docker-compose.local.yml # standalone local stack
RUNBOOK.md               # step-by-step server deploy
```

---

## What works today

| Capability                                             | Status                                     |
| ------------------------------------------------------ | ------------------------------------------ |
| Local full stack (`bootstrap-local.sh`)                | ✅ working                                 |
| Agent loop: note → tick → spawn → reason               | ✅ working                                 |
| Per-project agent isolation (filesystem-scoped)        | ✅ working                                 |
| Platform confirmation + mobile-cost checkpoint         | ✅ working                                 |
| Android hello-world scaffold → **buildable APK**       | ✅ verified                                |
| Vault ↔ CouchDB ↔ device sync                          | ✅ working                                 |
| Infra provisioning (Supabase/Railway/OpenPanel/SigNoz) | 🚧 stub                                    |
| Cloudflare preview deploy                              | 🚧 written, needs a token                  |
| Server deployment                                      | 📄 documented in `RUNBOOK.md`, not yet run |

Stubs exit non-zero on purpose, so a run stops visibly instead of pretending a
project was fully provisioned. Contributions welcome.

---

## Deploying to a server

The server design runs this as a **second, isolated instance** next to a
personal `ghiath` assistant, sharing only KeiRouter and one Caddy reverse proxy.
Full steps — including the safety checks that keep the existing instance
untouched — are in **[`RUNBOOK.md`](RUNBOOK.md)**. The short version:

```bash
./scripts/preflight.sh     # prove no port/name/DB collision
./scripts/provision.sh     # provision alongside, never replacing
./scripts/validate.sh      # includes a "personal instance intact" section
```

## Relationship to ghiath

`ippang` is the engineering half; `ghiath` is a personal/household assistant
instance. They are deliberately isolated — separate databases, credentials,
agents, and Telegram bots — so a runaway engineering agent can never reach
personal data. See `RUNBOOK.md` for how the two coexist on one box.

---

## Credits

Built on [hermes-agent](https://hermes-agent.nousresearch.com),
[KeiRouter](https://github.com/mydisha/keirouter),
[Obsidian Self-hosted LiveSync](https://github.com/vrtmrz/obsidian-livesync),
CouchDB and Qdrant. Android output uses the official
[Android CLI](https://developer.android.com/tools/agents/android-cli), AGP,
Kotlin and Jetpack Compose.

MIT licensed. This is a personal system shared as-is — no support guarantees,
but issues and forks are welcome.
