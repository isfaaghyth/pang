#!/usr/bin/env bash
#
# provision.sh - stand up the engineering stack. Idempotent: every step is
# check-before-create, so re-running is a no-op on anything already done.
#
#   ./scripts/preflight.sh && ./scripts/provision.sh
#
# ---------------------------------------------------------------------------
# WHAT THIS NEVER DOES
# ---------------------------------------------------------------------------
#   - read, write or `cd` into ~/ghiath
#   - run ~/ghiath/scripts/hermes.sh. That script sources ~/ghiath/agents.conf,
#     which on this VPS is still the retired three-agent format (PRIMARY_/
#     ASSISTANT_/ENGINEER_/RESEARCHER_) describing ippang, kuli, nyai and
#     pakprof. Running it would reconfigure all four live profiles.
#   - touch the ghiath compose project, its containers, its network or its
#     volumes. Every docker command here is pinned with --project-name ippang.
#   - bind port 80 or 443 (ghiath-caddy owns them; ingress is the tunnel)
#   - write a DNS record outside *.projects.ghiath.id

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# Export BOTH so `docker compose` (a child process) can interpolate ${ENG_VAULT},
# ${ENG_COLLECTION}, etc. agents.conf is config, not secrets, so exporting is fine.
set -a
# shellcheck disable=SC1091
source "$ROOT/agents.conf"
# shellcheck disable=SC1091
source "$ROOT/.env"
set +a

step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }
skip() { printf '    \033[33mskip\033[0m  %s\n' "$1"; }
did()  { printf '    \033[32mdone\033[0m  %s\n' "$1"; }

DC=(sudo docker compose --project-name "$COMPOSE_PROJECT_NAME" -f "$ROOT/docker-compose.yml")
# shellcheck source=lib-profile.sh
source "$ROOT/scripts/lib-profile.sh"

# --- hard guards -----------------------------------------------------------
case "$ROOT" in "$HOME/ghiath"*) echo "FATAL: refusing to run from inside ~/ghiath" >&2; exit 1 ;; esac
"$ROOT/scripts/preflight.sh" >/dev/null 2>&1 || { echo "FATAL: preflight failed. Run it directly to see why." >&2; exit 1; }
for V in COUCHDB_PASSWORD N8N_ENCRYPTION_KEY ENG_TELEGRAM_BOT_TOKEN KEIROUTER_VIRTUAL_KEY; do
	[ -n "${!V:-}" ] || { echo "FATAL: $V is unset in .env" >&2; exit 1; }
done

# ---------------------------------------------------------------------------
step "1/9  Directories"
# ---------------------------------------------------------------------------
for D in "$IPPANG_ROOT" "$IPPANG_ROOT/_shared" "$ENG_VAULT" "$ENG_VAULT/_common" "$ENG_VAULT/_templates" \
         "$ROOT/data/couchdb" "$ROOT/data/qdrant" "$ROOT/data/n8n" "$ROOT/data/ntfy"; do
	if [ -d "$D" ]; then skip "$D"; else mkdir -p "$D"; did "created $D"; fi
done
# n8n runs as uid 1000 and CouchDB as 5984; both refuse to start on a root-owned
# bind mount. Set ownership now rather than debugging a crash-loop later.
sudo chown -R 5984:5984 "$ROOT/data/couchdb"
sudo chown -R 1000:1000 "$ROOT/data/n8n"
did "data dir ownership set (couchdb 5984, n8n 1000)"

# ---------------------------------------------------------------------------
step "2/9  Read-only upstream clone (docker build context only)"
# ---------------------------------------------------------------------------
# git clone, never `cp -r ~/ghiath`. A raw copy of the live directory drags in
# runtime state that is meaningless-to-harmful outside its own instance:
# couchdb/ shard files and replication checkpoints, qdrant/ segments,
# n8n/database.sqlite, keirouter/keirouter.db - plus the personal .env with
# both Telegram tokens in it.
if [ -d "$IPPANG_ROOT/_upstream/.git" ]; then
	skip "_upstream already cloned"
else
	git clone --depth 1 git@github.com:isfaaghyth/ghiath.git "$IPPANG_ROOT/_upstream"
	did "cloned ghiath -> _upstream"
fi
rm -f "$IPPANG_ROOT/_upstream/.env" "$IPPANG_ROOT/_upstream/agents.conf" 2>/dev/null || true
did "stripped any config that came with the clone"

# ---------------------------------------------------------------------------
step "3/9  ntfy server config"
# ---------------------------------------------------------------------------
if [ -f "$ROOT/ntfy/server.yml" ]; then
	skip "ntfy/server.yml exists"
else
	mkdir -p "$ROOT/ntfy"
	# deny-all by default; the publisher user and the phone accounts are added
	# after first start. Same posture as the personal instance's ntfy.
	cat > "$ROOT/ntfy/server.yml" <<-YML
	base-url: "${NTFY_BASE_URL}"
	listen-http: ":80"
	cache-file: "/var/lib/ntfy/cache.db"
	auth-file: "/var/lib/ntfy/auth.db"
	auth-default-access: "deny-all"
	behind-proxy: true
	YML
	did "wrote ntfy/server.yml (deny-all)"
fi

# ---------------------------------------------------------------------------
step "4/9  Start the stack"
# ---------------------------------------------------------------------------
# The livesync-bridge image is reused from the personal stack's build. It
# cannot be rebuilt on this VPS: jsr.io is behind Cloudflare, which blocks the
# datacenter IP range, so `deno cache` fails. Reusing an image is read-only.
if ! sudo docker image inspect ghiath-livesync-bridge >/dev/null 2>&1; then
	echo "FATAL: image 'ghiath-livesync-bridge' not found." >&2
	echo "       Build it on the Mac and ship it:" >&2
	echo "         docker save ghiath-livesync-bridge | ssh ghiath 'sudo docker load'" >&2
	exit 1
fi
# The shared network is external (attach-only). It must already exist - it
# always does while the personal stack is up. Fail clearly if the personal
# stack is down rather than letting compose create an empty look-alike.
if ! sudo docker network inspect "$SHARED_INGRESS_NETWORK" >/dev/null 2>&1; then
	echo "FATAL: shared network '$SHARED_INGRESS_NETWORK' not found." >&2
	echo "       Is the personal stack up? (cd ~/ghiath && sudo docker compose ps)" >&2
	exit 1
fi
"${DC[@]}" up -d
did "ippang stack up: private $DOCKER_NETWORK + attached $SHARED_INGRESS_NETWORK"

# ---------------------------------------------------------------------------
step "5/9  CouchDB init (this instance's server only)"
# ---------------------------------------------------------------------------
"$ROOT/scripts/couch-init.sh"

# ---------------------------------------------------------------------------
step "6/9  Qdrant collection"
# ---------------------------------------------------------------------------
if curl -sf "$QDRANT_URL/collections/$ENG_COLLECTION" >/dev/null 2>&1; then
	skip "collection '$ENG_COLLECTION' exists"
else
	curl -sf -X PUT "$QDRANT_URL/collections/$ENG_COLLECTION" \
		-H 'Content-Type: application/json' \
		-d '{"vectors":{"size":768,"distance":"Cosine"}}' >/dev/null
	did "created collection '$ENG_COLLECTION' on the ippang qdrant"
fi

# ---------------------------------------------------------------------------
step "7/9  LiveSync bridge config"
# ---------------------------------------------------------------------------
# Generated, never committed - it holds the CouchDB password. One group, two
# peers, pointed at THIS instance's couchdb service name on the ippang network.
# There is no work/home peer here, and no route from this network to
# ghiath_default, so this bridge has no path to a personal database even if the
# config were wrong.
mkdir -p "$ROOT/livesync-bridge"
COUCHDB_USER="$COUCHDB_USER" COUCHDB_PASSWORD="$COUCHDB_PASSWORD" \
LIVESYNC_ENG_DB="$LIVESYNC_ENG_DB" LIVESYNC_ENG_PASSPHRASE="${LIVESYNC_ENG_PASSPHRASE:-}" \
python3 - > "$ROOT/livesync-bridge/config.json" <<'PY'
import json, os
peer = {
    "type": "couchdb", "name": "eng-remote", "group": "eng",
    "database": os.environ["LIVESYNC_ENG_DB"],
    # Service name on the ippang network, resolving to ippang-couchdb.
    "url": "http://couchdb:5984",
    "username": os.environ["COUCHDB_USER"],
    "password": os.environ["COUCHDB_PASSWORD"],
    # Required. A missing baseDir crashes the watcher with
    # 'Path must be a string, received "undefined"'. "" = whole vault.
    "baseDir": "",
}
if os.environ.get("LIVESYNC_ENG_PASSPHRASE"):
    peer["passphrase"] = os.environ["LIVESYNC_ENG_PASSPHRASE"]
store = {
    "type": "storage", "name": "eng-vault", "group": "eng",
    "baseDir": "./data/vault-project/", "scanOfflineChanges": True,
}
print(json.dumps({"peers": [peer, store]}, indent=2))
PY
chmod 600 "$ROOT/livesync-bridge/config.json"
"${DC[@]}" up -d livesync-bridge
did "bridge config written (mode 600) and bridge restarted"

# ---------------------------------------------------------------------------
step "8/9  hermes 'engineer' profile"
# ---------------------------------------------------------------------------
if [ -d "$HOME/.hermes/profiles/$ENGINEER_NAME" ]; then
	skip "profile '$ENGINEER_NAME' exists - reconfiguring in place"
else
	hermes profile create "$ENGINEER_NAME"; did "created profile '$ENGINEER_NAME'"
fi

# THE ONE SHARED RESOURCE: keirouter, over host loopback, with our own key.
hermes -p "$ENGINEER_NAME" config set model.default   "$ENGINEER_MODEL"
hermes -p "$ENGINEER_NAME" config set model.provider  custom
hermes -p "$ENGINEER_NAME" config set model.base_url  "$KEIROUTER_BASE_URL"
hermes -p "$ENGINEER_NAME" config set model.api_key   "$KEIROUTER_VIRTUAL_KEY"
hermes -p "$ENGINEER_NAME" config set subagents.model "$ENGINEER_SUBAGENT_MODEL"
did "model + shared keirouter (own virtual key)"

hermes -p "$ENGINEER_NAME" config set platforms.telegram.bot_token     "$ENG_TELEGRAM_BOT_TOKEN"
hermes -p "$ENGINEER_NAME" config set platforms.telegram.allowed_chats "[$TELEGRAM_CHAT_ID]"
did "telegram bound and restricted to chat $TELEGRAM_CHAT_ID"

# Filesystem scoping. The orchestrator sees the engineering tree and nothing
# above it, so it cannot read ~/ghiath/vault-work even by absolute path.
hermes -p "$ENGINEER_NAME" config set workspace.root "$IPPANG_ROOT"
hermes -p "$ENGINEER_NAME" config set workspace.deny "[$HOME/ghiath]"
did "workspace scoped to $IPPANG_ROOT; ~/ghiath denied"

# Soul + skills. The android-dev skill and the engineer role make this profile
# an Android/KMP orchestrator out of the box. Both are idempotent: the skill
# copy is additive, the role replaces its own managed block.
seed_skills "$ENGINEER_NAME"
write_soul "$ENGINEER_NAME" "$ROOT/souls/engineer.md"

# Android toolchain check. The SDK is installed once, separately (it is ~4GB and
# needs apt for the JDK). Flag it rather than silently shipping an engineer that
# cannot build the thing Isfa mainly builds.
if [ -f "$IPPANG_ROOT/_shared/android-env.sh" ]; then
	did "android toolchain present ($IPPANG_ROOT/_shared/android-sdk)"
else
	skip "android SDK not installed yet - run ./scripts/install-android-sdk.sh"
fi

# Writes ~/.config/systemd/user/hermes-gateway-engineer.service - a NEW unit.
# The four existing hermes-gateway-*.service units are not read or modified.
PORT="$ENGINEER_PORT" hermes --profile "$ENGINEER_NAME" gateway install \
	--force --start-now --start-on-login
did "gateway installed: hermes-gateway-${ENGINEER_NAME}.service"

# ---------------------------------------------------------------------------
step "9/9  n8n workflows (this instance's own n8n)"
# ---------------------------------------------------------------------------
if [ -z "${N8N_API_KEY:-}" ]; then
	cat <<-EOF
	    skip  N8N_API_KEY unset.

	          The ippang n8n is now running at $N8N_BASE_URL (public:
	          https://$N8N_PUBLIC_HOST). Open it and CREATE THE OWNER ACCOUNT
	          IMMEDIATELY - until it exists, anyone who reaches the URL can
	          claim the instance. Then Settings -> API -> Create API Key, put it
	          in .env, and re-run:  ./scripts/n8n-import.sh
	EOF
else
	"$ROOT/scripts/n8n-import.sh"
fi

echo
echo "Provisioning complete. Next: ./scripts/validate.sh"
