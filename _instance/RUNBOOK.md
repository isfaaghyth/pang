# RUNBOOK — rename ghiath, deploy ippang, keep every ghiath session alive

Execute the phases in order. Each ends with a checkpoint you must pass before
moving on. If a checkpoint fails, stop and use the matching rollback — never
push forward through a red check.

Two machines are involved:
- **Mac** (`~/ghiath`, `~/ippang`) — where you build/ship from.
- **VPS** (`ssh ghiath` → `ubuntu@43.159.42.70`) — where both instances run.

---

## The invariants — what keeps ghiath's sessions safe

These are true at every step. If a command you're about to run would break one,
it is the wrong command.

1. **Never run `~/ghiath/scripts/hermes.sh`** (or `make agents`, `make reinstall`
   in ghiath). It sources ghiath's `agents.conf`, which is still the retired
   three-agent format, and would reconfigure the live `ippang`/`kuli`/`nyai`/
   `pakprof` profiles. The ippang instance has its own `provision.sh` and never
   calls it.
2. **Never `docker compose down` inside `~/ghiath`.** The ippang stack is a
   separate compose project; you operate it only from `~/ippang/_instance`.
3. **`N8N_ENCRYPTION_KEY` in `~/ghiath/.env` is never changed.** It decrypts the
   personal n8n's saved credentials. We recreate the personal n8n container, but
   with the same key, so "Ghiath Router" and "Ghiath Reminder Ack" survive.
4. **The four `hermes-gateway-*.service` units are never touched.** ippang adds
   `hermes-gateway-engineer.service` — a new unit, installed by hermes itself.
5. **Only three files in `~/ghiath` are edited: `caddy/Caddyfile`, `.env`, and
   nothing else.** Both are backed up first and restored by a single command.

---

## PHASE 0 — Snapshot & safety net  (VPS, read-only + backups)

```bash
ssh ghiath
cd ~/ghiath

# Record the exact "healthy" state to diff against later.
systemctl --user list-units 'hermes-gateway-*' --no-pager > ~/pre-change-gateways.txt
sudo docker ps --format '{{.Names}}\t{{.Status}}' | sort > ~/pre-change-containers.txt
U=$(grep -E '^COUCHDB_USER=' .env|cut -d= -f2-); P=$(grep -E '^COUCHDB_PASSWORD=' .env|cut -d= -f2-)
curl -s -u "$U:$P" http://127.0.0.1:5984/_all_dbs > ~/pre-change-couchdbs.txt

# Backups of the only two files we will edit.
cp caddy/Caddyfile caddy/Caddyfile.pre-rename
cp .env            .env.pre-rename

cat ~/pre-change-gateways.txt | grep hermes   # expect ippang, kuli, nyai, pakprof running
cat ~/pre-change-couchdbs.txt                 # expect ghiath, ghiath-home, ... vault-work
```

**✅ Checkpoint 0:** four gateways `running`; nine `ghiath-*` containers up; the
db list captured. If any gateway is already down, fix that first — do not layer
changes on a sick box.

---

## PHASE 1 — Ship prerequisites  (Mac → VPS)

```bash
# 1a. The livesync-bridge image cannot be built on the VPS (jsr.io blocks the
#     datacenter IP). Ship the one the personal stack already built.
#     If `docker images` on the VPS already lists ghiath-livesync-bridge, skip.
ssh ghiath 'sudo docker images | grep livesync-bridge' \
  || docker save ghiath-livesync-bridge | ssh ghiath 'sudo docker load'

# 1b. Ship the ippang overlay (never the .env / agents.conf / data).
rsync -av --exclude .env --exclude agents.conf --exclude data/ \
      ~/ippang/ ghiath:~/ippang/
```

**✅ Checkpoint 1:** `ssh ghiath 'ls ~/ippang/_instance/scripts'` lists the
scripts; `ssh ghiath 'sudo docker images | grep ghiath-livesync-bridge'` returns
a row.

---

## PHASE 2 — DNS first  (Cloudflare dashboard)

Add six A records in the `ghiath.id` zone, all → `43.159.42.70`:

```
couch.personal.ghiath.id   n8n.personal.ghiath.id   ntfy.personal.ghiath.id
couch.work.ghiath.id       n8n.work.ghiath.id       ntfy.work.ghiath.id
```

Leave the old `couch/n8n/ntfy.ghiath.id` records in place for now (delete them
in Phase 6, after cutover is proven).

```bash
# Wait until all six resolve before touching Caddy, or Let's Encrypt rate-limits.
for h in couch.personal n8n.personal ntfy.personal couch.work n8n.work ntfy.work; do
  printf '%s -> %s\n' "$h.ghiath.id" "$(dig +short $h.ghiath.id | tail -1)"
done
```

**✅ Checkpoint 2:** every line prints `43.159.42.70`.

---

## PHASE 3 — Rename ghiath's domains  (VPS, the only prod edit)

Full detail and the exact diffs are in `caddy/Caddyfile.patch.md`. In short:

```bash
ssh ghiath
cd ~/ghiath

# 3a. Edit caddy/Caddyfile: rename couch/n8n/ntfy.ghiath.id -> *.personal., and
#     add the three *.work. blocks (work-couchdb:5984, work-n8n:5679, work-ntfy:80).
$EDITOR caddy/Caddyfile

# 3b. Edit .env: move the three hostnames the personal services advertise.
#     N8N_HOST, N8N_WEBHOOK_URL, NTFY_BASE_URL  ->  *.personal.ghiath.id
#     DO NOT touch N8N_ENCRYPTION_KEY, COUCHDB_*, or anything else.
$EDITOR .env

# 3c. Validate the Caddyfile INSIDE the running container before it goes live.
sudo docker exec ghiath-caddy caddy validate --config /etc/caddy/Caddyfile

# 3d. Graceful reload — personal sites keep serving; new certs issue.
sudo docker exec ghiath-caddy caddy reload --config /etc/caddy/Caddyfile

# 3e. Recreate ONLY the two personal containers that read the changed .env.
#     Data is bind-mounted; same encryption key; workflows and creds survive.
sudo docker compose --profile addon up -d n8n ntfy

sudo docker logs --tail 40 ghiath-caddy    # watch personal certs land
```

The `*.work.` sites will return 502 until Phase 5 — that is expected; the
backend does not exist yet, but Caddy still issues their certs.

**✅ Checkpoint 3 (ghiath still healthy — the important one):**

```bash
curl -sI https://couch.personal.ghiath.id | head -1     # HTTP 200 or 401
curl -sI https://n8n.personal.ghiath.id   | head -1     # HTTP 200/302
# personal n8n workflows intact after the recreate:
sudo docker exec ghiath-n8n n8n list:workflow           # Ghiath Router + Reminder Ack
# sessions untouched:
systemctl --user is-active hermes-gateway-ippang hermes-gateway-kuli \
                          hermes-gateway-nyai   hermes-gateway-pakprof
```

All four gateways `active`, both workflows listed, both personal URLs answer.
If not → **rollback:** restore `Caddyfile.pre-rename` + `.env.pre-rename`,
`caddy reload`, `docker compose --profile addon up -d n8n ntfy`.

---

## PHASE 4 — Configure ippang  (VPS)

```bash
cd ~/ippang/_instance
cp agents.conf.example agents.conf
cp .env.example .env && chmod 600 .env

# Fresh secrets — NEW values, never copied from ghiath.
./scripts/gen-secrets.sh          # paste COUCHDB_PASSWORD + N8N_ENCRYPTION_KEY into .env

$EDITOR .env
#   Required now (stack won't come up without them):
#     COUCHDB_PASSWORD          (from gen-secrets)
#     N8N_ENCRYPTION_KEY        (from gen-secrets)
#     ENG_TELEGRAM_BOT_TOKEN    (a NEW @BotFather bot — not either ghiath bot)
#     TELEGRAM_CHAT_ID          (@userinfobot)
#     KEIROUTER_VIRTUAL_KEY     (router.ghiath.id -> new virtual key "ippang-eng")
#   Leave blank until you deploy your first project:
#     CLOUDFLARE_*, BASECAMP_*, SUPABASE_*, RAILWAY_*, OPENPANEL_*, SIGNOZ_*
```

Create the `ippang-eng` keirouter key in the dashboard now (a new key never
affects the existing ones the personal agents use).

**✅ Checkpoint 4:** the five required values are set; `ENG_TELEGRAM_BOT_TOKEN`
is a bot you just created, distinct from both ghiath bots.

---

## PHASE 5 — Provision & validate ippang  (VPS)

```bash
cd ~/ippang/_instance

# 5a. Prove no collision. Exit 1 = STOP and read the FAIL lines.
./scripts/preflight.sh

# 5b. Provision. Idempotent; every docker call pinned --project-name ippang.
./scripts/provision.sh
```

`provision.sh` will pause at the n8n step if `N8N_API_KEY` is unset (it is).
Do this when prompted:

```bash
# Open the new n8n and create the OWNER ACCOUNT immediately (until it exists,
# anyone reaching the URL can claim it):
#   https://n8n.work.ghiath.id
# Then Settings -> API -> Create API Key, paste into .env as N8N_API_KEY, and:
./scripts/n8n-import.sh
```

Set up the ippang ntfy publisher (it starts deny-all):

```bash
sudo docker exec ippang-ntfy ntfy user add --role=admin ippang
sudo docker exec ippang-ntfy ntfy token add ippang   # paste tk_... into .env NTFY_ENG_TOKEN
```

```bash
# 5c. Validate everything, including the "personal instance intact" section.
./scripts/validate.sh
```

**✅ Checkpoint 5:** `validate.sh` ends `N passed, 0 failed`. Sections 2
(network topology) and 7 (personal intact) MUST be clean. Then activate the two
`[ippang]` workflows in the n8n UI (not before — a half-configured trigger must
not fire).

---

## PHASE 6 — Deploy the agentic workflow  (VPS)

The stack from Phase 5 is just infrastructure. This phase makes it *agentic*:
a note you write becomes a provisioned project.

**How the trigger actually works.** hermes agents have no HTTP endpoint — the
gateway is a Telegram long-poller and binds nothing — so an agent is invoked by
a detached CLI one-shot, `hermes -p <profile> -z <prompt>`. The trigger is a
`hermes cron` tick script, the same mechanism ghiath uses for reminders and
handoffs. n8n is NOT in this path.

```bash
cd ~/ippang/_instance

# 6a. Seed the tick script into the shared ~/.hermes/scripts/ directory.
#     It refuses to overwrite ghiath's reminder-tick.py / vault-tick.py.
./scripts/seed-cron.sh

# 6b. Register the job. Use a cron EXPRESSION - a bare '1m' means "once, a
#     minute from now", the mistake commit b477999 fixed on the ghiath side.
hermes cron create '* * * * *' --no-agent --script project-tick.py \
    --deliver telegram --name ippang-projects

hermes cron list      # ippang-projects must show RECURRING, not "once in ..."
hermes cron status    # scheduler running
```

Confirm ghiath's two jobs are still registered and untouched:

```bash
hermes cron list | grep -E 'ghiath|ippang'   # expect ghiath-* AND ippang-projects
```

### 6c. End-to-end test with a throwaway project

```bash
mkdir -p ~/ippang/vault-project/smoketest
sed -e 's/__PROJECT__/smoketest/g' -e 's/__PLATFORM__/web/g' \
    -e 's/__PORT__/8650/g' -e "s/__DATE__/$(date -Iseconds)/g" \
    ~/ippang/vault-project/_templates/00-context.md \
    > ~/ippang/vault-project/smoketest/00-context.md

# Note starts at status: backlog. Nothing should fire yet.
sleep 70; tail -5 ~/.hermes/ippang-spawn.log 2>/dev/null || echo "(no spawn - correct)"

# Now fire it: backlog -> in-progress is the trigger.
sed -i 's/^status: backlog/status: in-progress/' \
    ~/ippang/vault-project/smoketest/00-context.md
```

**✅ Checkpoint 6:** within ~60s the engineering Telegram bot messages you
asking "Web, Mobile, or Backend-only?". Confirm with:

```bash
journalctl --user -u hermes-gateway-engineer -n 30 --no-pager
tail -20 ~/.hermes/ippang-spawn.log
cat ~/.hermes/ippang-project-state.json   # {"smoketest": {"acted": "in-progress"}}
```

Edit the note again *without* changing `status` — nothing should re-fire. That
is the debounce. Then tear down:

```bash
./scripts/teardown-project.sh smoketest --destroy
```

### 6d. Android toolchain  (VPS, once)

Isfa mainly ships Android apps, so the engineering box needs the Android CLI.
Install it once — it is ~4GB and shared by every project, so it lives in
`~/ippang/_shared/android-sdk`, not per-project.

```bash
cd ~/ippang/_instance
./scripts/install-android-sdk.sh      # JDK 17 (apt) + cmdline-tools + platform 35 + build-tools
```

Verify:

```bash
source ~/ippang/_shared/android-env.sh
adb --version && sdkmanager --list_installed
```

This adds three capabilities to the instance, all idempotent and re-runnable:

- **The CLI toolchain** — `adb`, `sdkmanager`, `gradle`/`./gradlew`, build-tools.
  No emulator (headless VPS); on-device work uses a real phone over
  `adb connect`.
- **A skill** — `skills/android-dev/SKILL.md`, seeded into the `engineer` profile
  and every `eng-<project>` profile. It teaches the build loop: source the env,
  `./gradlew assembleDebug` / `testDebugUnitTest` / `lint` / `bundleRelease`,
  memory tuning for a small VPS, and the "never commit keystore/local.properties"
  rules.
- **A soul** — `souls/engineer.md` and `souls/project.md`, written into each
  profile's `SOUL.md` managed block. The engineer is an Android/KMP orchestrator
  by default; each project agent knows its boundaries and the toolchain.

If you provisioned in Phase 5 BEFORE installing the SDK, re-run `provision.sh` —
it is idempotent and will now find the toolchain and confirm it. New projects
created with platform `android` or `kmp` automatically get `local.properties`
(so `./gradlew` needs no env) and Android signing vars in their `.env`.

```bash
# an Android project, end to end:
./scripts/new-project.sh myapp android      # stops at the cost checkpoint
./scripts/scaffold.sh    myapp android --i-confirm-mobile-cost
```

### What runs, and what is still a stub

| Stage | Mechanism | Status |
|---|---|---|
| 4.1 Ingestion | `project-tick.py` (hermes cron, 60s) | **working** |
| 4.2 Isolation | `workspace.root`/`deny` per `eng-<project>` profile | **working** |
| 4.3 Platform confirm | orchestrator asks over Telegram; mobile gate in `new-project.sh` | **working** |
| Android toolchain | `install-android-sdk.sh` + `android-dev` skill + souls | **working** |
| 4.4 Scaffolding | `scaffold.sh` (web + android/kmp) | stub (exit 2) |
| 4.4 Infra provisioning | `provision-infra.sh` (Supabase/Railway/OpenPanel/SigNoz) | stub (exit 2) |
| 4.4 Preview deploy | `cloudflare-route.sh` | **written**, needs `CLOUDFLARE_*` |
| 4.4/5 Basecamp | `basecamp-sync.sh` + optional n8n webhook | stub (exit 2) |
| 4.5 Docs/reporting | vault templates + tick reports terminal status | **working** |

The loop runs end-to-end today through platform confirmation and project/profile
creation. The four stubs `exit 2` on purpose, so a run stops visibly instead of
claiming a project was provisioned when no infrastructure was created. They need
live provider credentials before they can be written and tested.

---

## PHASE 7 — Devices & cutover  (any machine)

You haven't synced Obsidian yet, so this is greenfield:

- **Obsidian LiveSync** — desktop + mobile:
  - Personal vault → URI `https://couch.personal.ghiath.id`, db `ghiath`
    (household devices: db `ghiath-home` only).
  - Engineering vault → URI `https://couch.work.ghiath.id`, db `ippang`.
- **ntfy app** — subscribe to `work-alarm` on `https://ntfy.work.ghiath.id`.
- Once personal LiveSync works on `*.personal.`, delete the old
  `couch/n8n/ntfy.ghiath.id` DNS records.

**✅ Checkpoint 7:** a note created on one device appears on another for each
vault; the two vaults never cross.

---

## Final verification — one command, run it a day later too

```bash
cd ~/ippang/_instance && ./scripts/validate.sh --production-only
```

Green here means: four ghiath gateways running, nine ghiath containers up, five
personal CouchDB dbs present, both personal Qdrant collections present, and
`~/ghiath/.env`/`agents.conf`/`Caddyfile`/vaults unmodified since. That is the
proof the existing sessions survived.

---

## Rollback index

| Undo | Command |
|---|---|
| Caddy + personal .env rename | restore `*.pre-rename`, `caddy reload`, `up -d n8n ntfy` |
| ippang stack | `cd ~/ippang/_instance && ./scripts/teardown-instance.sh` |
| one ippang project | `./scripts/teardown-project.sh <name> --archive` |
| DNS | delete the `*.work.` and `*.personal.` records; re-add bare names |

Nothing above deletes a hermes profile, a CouchDB database, or a data volume.
