#!/usr/bin/env bash
#
# bootstrap-local.sh - stand up the ippang agentic workflow LOCALLY on macOS,
# for a trial run before deploying to the VPS. Idempotent.
#
#   ./scripts/bootstrap-local.sh
#
# This is the local-mode counterpart to provision.sh. It deliberately does NOT:
#   - use sudo (Docker Desktop runs as your user)
#   - install a systemd unit (macOS has no systemd; the engineer runs headless
#     or, if you set a Telegram token, hermes installs a launchd gateway)
#   - touch ~/ghiath, or run ~/ghiath/scripts/hermes.sh
#   - do any collision check against a personal instance (there is none locally)
#
# It brings up the local stack (docker-compose.local.yml), configures the
# engineer profile with its soul + android skill, creates the vault, and tells
# you exactly how to fire the loop by hand.

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }
did()  { printf '    \033[32mdone\033[0m  %s\n' "$1"; }
skip() { printf '    \033[33mskip\033[0m  %s\n' "$1"; }
warn() { printf '    \033[33mWARN\033[0m  %s\n' "$1"; }

[ "$(uname)" = "Darwin" ] || warn "not macOS - this script targets a local Mac trial"

# --- 0. Docker must be running ---------------------------------------------
if ! docker info >/dev/null 2>&1; then
	echo "FATAL: Docker Desktop is not running." >&2
	echo "       Start it (open -a Docker), wait for the whale icon, then re-run." >&2
	exit 1
fi

# shellcheck disable=SC1091
source "$ROOT/scripts/lib-profile.sh"

# --- 1. config -------------------------------------------------------------
step "1/8  Local config (agents.conf + .env)"
[ -f "$ROOT/agents.conf" ] || cp "$ROOT/agents.conf.example" "$ROOT/agents.conf"
if [ ! -f "$ROOT/.env" ]; then
	cp "$ROOT/.env.example" "$ROOT/.env"; chmod 600 "$ROOT/.env"
	# Fill the empty placeholders in-place (hex values, no regex-special chars),
	# then append KEIROUTER_MASTER_KEY, which .env.example does not carry. Filling
	# rather than appending avoids duplicate keys that break naive `grep KEY=`.
	perl -i -pe "s|^COUCHDB_PASSWORD=\$|COUCHDB_PASSWORD=$(openssl rand -hex 16)|" "$ROOT/.env"
	perl -i -pe "s|^N8N_ENCRYPTION_KEY=\$|N8N_ENCRYPTION_KEY=$(openssl rand -hex 24)|" "$ROOT/.env"
	grep -q "^KEIROUTER_MASTER_KEY=" "$ROOT/.env" || echo "KEIROUTER_MASTER_KEY=$(openssl rand -base64 32)" >> "$ROOT/.env"
	did "wrote .env with fresh local secrets"
else
	skip ".env exists - leaving it"
fi
# Export BOTH agents.conf and .env so `docker compose` (a child process) can
# interpolate ${ENG_VAULT}, ${ENG_COLLECTION}, etc. agents.conf is not a secret
# file, so exporting it is fine.
set -a
# shellcheck disable=SC1091
source "$ROOT/agents.conf"
source "$ROOT/.env"
set +a

# Ensure a KEIROUTER_MASTER_KEY exists (needed to start keirouter).
if ! grep -qE '^KEIROUTER_MASTER_KEY=.+' "$ROOT/.env"; then
	echo "KEIROUTER_MASTER_KEY=$(openssl rand -base64 32)" >> "$ROOT/.env"
	set -a; source "$ROOT/.env"; set +a
	did "generated KEIROUTER_MASTER_KEY"
fi

# --- 2. qdrant-indexer build context ---------------------------------------
# Locally the only thing _upstream provides is the qdrant-indexer build context,
# and that code already exists at ~/ghiath/qdrant-indexer. Copying just that one
# subdir (Dockerfile + indexer.py + requirements.txt - no .env, no runtime
# state) avoids needing GitHub SSH, which is not authorized from this shell.
step "2/8  qdrant-indexer build context"
if [ -d "$IPPANG_ROOT/_upstream/qdrant-indexer" ]; then
	skip "_upstream/qdrant-indexer present"
elif [ -d "$HOME/ghiath/qdrant-indexer" ]; then
	mkdir -p "$IPPANG_ROOT/_upstream"
	cp -R "$HOME/ghiath/qdrant-indexer" "$IPPANG_ROOT/_upstream/qdrant-indexer"
	# Never carry compiled bytecode or a stray env into the build context.
	rm -rf "$IPPANG_ROOT/_upstream/qdrant-indexer/__pycache__" \
	       "$IPPANG_ROOT/_upstream/qdrant-indexer/.env" 2>/dev/null || true
	did "copied qdrant-indexer from local ~/ghiath (code only)"
else
	echo "FATAL: no build context. Expected ~/ghiath/qdrant-indexer to exist." >&2
	echo "       If your repo lives elsewhere, copy its qdrant-indexer/ dir to" >&2
	echo "       $IPPANG_ROOT/_upstream/qdrant-indexer and re-run." >&2
	exit 1
fi

# --- 3. directories --------------------------------------------------------
step "3/8  Directories + vault templates"
for D in "$ENG_VAULT" "$ENG_VAULT/_common" "$ROOT/data/couchdb" "$ROOT/data/qdrant" \
         "$ROOT/data/n8n" "$ROOT/data/ntfy" "$ROOT/data/keirouter"; do
	mkdir -p "$D"
done
# Templates ship in the repo overlay; make sure they are in the vault.
if [ ! -f "$ENG_VAULT/_templates/00-context.md" ]; then
	mkdir -p "$ENG_VAULT/_templates"
	cp "$IPPANG_ROOT/vault-project/_templates/"*.md "$ENG_VAULT/_templates/" 2>/dev/null \
		|| warn "vault templates not found at $IPPANG_ROOT/vault-project/_templates"
fi
did "vault at $ENG_VAULT"

# --- 4. bridge config (before the stack, the bridge mounts it) -------------
step "4/8  LiveSync bridge config"
mkdir -p "$ROOT/livesync-bridge"
COUCHDB_USER="$COUCHDB_USER" COUCHDB_PASSWORD="$COUCHDB_PASSWORD" \
LIVESYNC_ENG_DB="$LIVESYNC_ENG_DB" LIVESYNC_ENG_PASSPHRASE="${LIVESYNC_ENG_PASSPHRASE:-}" \
python3 - > "$ROOT/livesync-bridge/config.json" <<'PY'
import json, os
peer = {
    "type": "couchdb", "name": "eng-remote", "group": "eng",
    "database": os.environ["LIVESYNC_ENG_DB"], "url": "http://couchdb:5984",
    "username": os.environ["COUCHDB_USER"], "password": os.environ["COUCHDB_PASSWORD"],
    "baseDir": "",
}
if os.environ.get("LIVESYNC_ENG_PASSPHRASE"):
    peer["passphrase"] = os.environ["LIVESYNC_ENG_PASSPHRASE"]
store = {"type": "storage", "name": "eng-vault", "group": "eng",
         "baseDir": "./data/vault-project/", "scanOfflineChanges": True}
print(json.dumps({"peers": [peer, store]}, indent=2))
PY
chmod 600 "$ROOT/livesync-bridge/config.json"
did "livesync-bridge/config.json (mode 600)"

# --- 5. bring up the local stack -------------------------------------------
step "5/8  docker compose up (local stack)"
DC=(docker compose --project-name ippang-local -f "$ROOT/docker-compose.local.yml")
echo "    building livesync-bridge (first run pulls deno + builds; give it a few minutes)"
"${DC[@]}" up -d --build
did "stack up (project ippang-local, network ippang_local)"

# --- 6. couchdb + qdrant init ----------------------------------------------
step "6/8  CouchDB + Qdrant init"
"$ROOT/scripts/couch-init.sh"
if ! curl -sf "$QDRANT_URL/collections/$ENG_COLLECTION" >/dev/null 2>&1; then
	curl -sf -X PUT "$QDRANT_URL/collections/$ENG_COLLECTION" \
		-H 'Content-Type: application/json' \
		-d '{"vectors":{"size":768,"distance":"Cosine"}}' >/dev/null && did "qdrant collection created"
else
	skip "qdrant collection exists"
fi

# --- 7. engineer profile (soul + skill) ------------------------------------
step "7/8  hermes 'engineer' profile"
if [ ! -d "$HOME/.hermes/profiles/$ENGINEER_NAME" ]; then
	hermes profile create "$ENGINEER_NAME"; did "created profile '$ENGINEER_NAME'"
else
	skip "profile '$ENGINEER_NAME' exists"
fi
hermes -p "$ENGINEER_NAME" config set model.default   "$ENGINEER_MODEL"
hermes -p "$ENGINEER_NAME" config set model.provider  custom
hermes -p "$ENGINEER_NAME" config set model.base_url  "$KEIROUTER_BASE_URL"
hermes -p "$ENGINEER_NAME" config set model.api_key   "${KEIROUTER_VIRTUAL_KEY:-}"
hermes -p "$ENGINEER_NAME" config set subagents.model "$ENGINEER_SUBAGENT_MODEL"
hermes -p "$ENGINEER_NAME" config set workspace.root  "$IPPANG_ROOT"
hermes -p "$ENGINEER_NAME" config set workspace.deny  "[$HOME/ghiath]"
seed_skills "$ENGINEER_NAME"
write_soul  "$ENGINEER_NAME" "$ROOT/souls/engineer.md"
did "engineer profile: model, workspace, soul + android skill"

# Telegram gateway is OPTIONAL locally. With a token, hermes installs a launchd
# gateway so the platform-confirmation round-trip works. Without one, you drive
# the engineer headless with `hermes -p engineer -z`.
if [ -n "${ENG_TELEGRAM_BOT_TOKEN:-}" ]; then
	hermes -p "$ENGINEER_NAME" config set platforms.telegram.bot_token     "$ENG_TELEGRAM_BOT_TOKEN"
	hermes -p "$ENGINEER_NAME" config set platforms.telegram.allowed_chats "[${TELEGRAM_CHAT_ID:-}]"
	PORT="$ENGINEER_PORT" hermes --profile "$ENGINEER_NAME" gateway install --force --start-now
	did "telegram gateway installed (launchd)"
else
	skip "no ENG_TELEGRAM_BOT_TOKEN - engineer runs headless (drive it with hermes -p engineer -z)"
fi

# --- 8. android toolchain check --------------------------------------------
step "8/8  Android toolchain"
if [ -f "$IPPANG_ROOT/_shared/android-env.sh" ]; then
	did "android toolchain present"
elif command -v sdkmanager >/dev/null 2>&1 || [ -d "$HOME/Library/Android/sdk" ]; then
	# Most Macs with Android Studio already have the SDK; point the env file at it.
	SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
	mkdir -p "$IPPANG_ROOT/_shared"
	printf 'export ANDROID_HOME="%s"\nexport ANDROID_SDK_ROOT="%s"\nexport PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"\n' \
		"$SDK" "$SDK" > "$IPPANG_ROOT/_shared/android-env.sh"
	did "reused existing Android SDK at $SDK -> _shared/android-env.sh"
else
	skip "no Android SDK found - install Android Studio, or run ./scripts/install-android-sdk.sh"
fi

cat <<EOF

============================================================================
Local stack is up. Before the agent can think, finish keirouter ONCE:

  1. open http://localhost:20180  (default login password: keirouter - change it)
  2. add your Anthropic and/or OpenRouter provider key
  3. create a virtual key, paste it into .env as KEIROUTER_VIRTUAL_KEY, then:
       hermes -p engineer config set model.api_key <that-key>

  (Shortcut: skip keirouter and point the engineer straight at a provider -
   your ~/ghiath/.env already has the keys:
       hermes -p engineer config set model.provider anthropic
       hermes -p engineer config set model.default  anthropic/claude-opus-4-8
       hermes -p engineer config set model.api_key  <ANTHROPIC_API_KEY> )

Then try the loop:  ./scripts/try-local.sh
============================================================================
EOF
