#!/usr/bin/env bash
#
# preflight.sh - prove the engineering stack collides with nothing the personal
# instance owns. READ-ONLY: writes nothing, starts nothing, stops nothing.
#
#   ./scripts/preflight.sh
#
# Exit 0 = clear to run provision.sh.  Exit 1 = collision; fix agents.conf.
#
# Under the fully-isolated model the surface to check is larger than it was for
# a shared-services design: every port, the network name, the compose project,
# every container name, and the three new DNS hostnames.

set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck disable=SC1091
source "$ROOT/agents.conf" 2>/dev/null || source "$ROOT/agents.conf.example"

FAIL=0
ok()   { printf '  \033[32mOK\033[0m    %s\n' "$1"; }
bad()  { printf '  \033[31mFAIL\033[0m  %s\n' "$1"; FAIL=1; }
note() { printf '  \033[33m..\033[0m    %s\n' "$1"; }
getenv() { { grep -E "^$1=" "$ROOT/.env" 2>/dev/null || true; } | head -n1 | cut -d= -f2- | tr -d "'\""; }

echo
echo "=== 1. What the personal instance occupies right now ==="
echo
echo "-- bound tcp --"
ss -tlnH 2>/dev/null | awk '{print $4}' | sed 's/.*://' | sort -un | tr '\n' ' ' | sed 's/^/   /'; echo
echo "-- containers --"
sudo -n docker ps --format '{{.Names}}' 2>/dev/null | sort | tr '\n' ' ' | sed 's/^/   /' || echo "   (needs sudo)"; echo
echo "-- networks --"
sudo -n docker network ls --format '{{.Name}}' 2>/dev/null | tr '\n' ' ' | sed 's/^/   /' || true; echo
echo "-- compose projects --"
sudo -n docker compose ls -a --format json 2>/dev/null | grep -oE '"Name":"[^"]+"' | cut -d'"' -f4 | tr '\n' ' ' | sed 's/^/   /' || true; echo
echo "-- hermes profiles --"
ls ~/.hermes/profiles/ 2>/dev/null | tr '\n' ' ' | sed 's/^/   /'; echo
echo "-- systemd gateway units --"
ls ~/.config/systemd/user/ 2>/dev/null | grep hermes-gateway | tr '\n' ' ' | sed 's/^/   /'; echo
echo

echo "=== 2. This instance's assignments vs. the above ==="
echo

# --- ports -----------------------------------------------------------------
# Every loopback port this stack publishes. A collision here is the failure
# mode that would actually take the personal instance down: docker refuses to
# start the second binder, but if the personal stack were restarted afterwards
# it is the one that would fail to come back.
check_port() {
	local p="$1" what="$2"
	if ss -tlnH 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${p}\$"; then
		bad "port $p ($what) is ALREADY BOUND"
	else
		ok "port $p ($what) is free"
	fi
}
check_port 5985 "ippang couchdb"
check_port 6335 "ippang qdrant rest"
check_port 6336 "ippang qdrant grpc"
check_port 5679 "ippang n8n"
check_port 8081 "ippang ntfy"
for P in 5984 5678 6333 6334 8080 20180 80 443; do
	for MINE in 5985 6335 6336 5679 8081; do
		[ "$P" = "$MINE" ] && bad "assignment $MINE collides with a personal-instance port"
	done
done
ok "no assignment overlaps 5984/5678/6333/6334/8080/20180/80/443"

# This stack must publish NO privileged port. Caddy owns 80/443 and cannot be
# bound twice; ingress is the SHARED ghiath-caddy, which reaches the work-*
# services over the shared docker network.
if grep -qE '^\s*-\s*"(80|443):' "$ROOT/docker-compose.yml"; then
	bad "docker-compose.yml publishes 80 or 443 - it must not; ingress is the shared Caddy"
else
	ok "stack publishes no privileged port (ingress via shared Caddy)"
fi

# --- docker identity -------------------------------------------------------
[ "$COMPOSE_PROJECT_NAME" = "ghiath" ] && bad "COMPOSE_PROJECT_NAME must not be 'ghiath'" \
	|| ok "compose project '$COMPOSE_PROJECT_NAME' is distinct"
[ "$DOCKER_NETWORK" = "ghiath_default" ] && bad "private DOCKER_NETWORK must not be ghiath_default" \
	|| ok "private network '$DOCKER_NETWORK' is distinct"
# The shared network is attached external (attach-only). Confirm it exists and
# that the compose file joins it rather than trying to create it.
if sudo -n docker network inspect "$SHARED_INGRESS_NETWORK" >/dev/null 2>&1; then
	ok "shared network '$SHARED_INGRESS_NETWORK' exists (will be attached, not created)"
else
	note "cannot verify '$SHARED_INGRESS_NETWORK' (needs sudo, or personal stack is down)"
fi
if grep -q 'external: true' "$ROOT/docker-compose.yml"; then
	ok "shared network declared external (attach-only; never created or removed here)"
else
	bad "compose does not declare the shared network external - it could try to manage ghiath_default"
fi
# The alias footgun: no service that joins the shared network may register the
# bare name 'couchdb'/'qdrant'/'n8n'/'ntfy' there, or it collides with a
# personal container. Assert the public services carry work-* names.
for S in work-couchdb work-n8n work-ntfy; do
	grep -qE "^\s*${S}:" "$ROOT/docker-compose.yml" \
		&& ok "public service '$S' has a unique shared-network name" \
		|| bad "expected service '$S' in docker-compose.yml (unique name on the shared net)"
done

# --- container names -------------------------------------------------------
RUNNING="$(sudo -n docker ps -a --format '{{.Names}}' 2>/dev/null || echo)"
for C in ippang-couchdb ippang-qdrant ippang-n8n ippang-ntfy \
         ippang-livesync-bridge ippang-qdrant-indexer; do
	if echo "$RUNNING" | grep -qx "$C"; then bad "container '$C' already exists"; else ok "container '$C' is free"; fi
done

# --- data dirs must not point into ~/ghiath --------------------------------
if grep -qE '\./data/|\$\{ENG_VAULT\}' "$ROOT/docker-compose.yml" && ! grep -q "$HOME/ghiath" "$ROOT/docker-compose.yml"; then
	ok "no bind mount references ~/ghiath"
else
	bad "docker-compose.yml references ~/ghiath - refusing"
fi
case "$IPPANG_ROOT" in
	"$HOME/ghiath"*) bad "IPPANG_ROOT is inside ~/ghiath" ;;
	*)               ok "workspace root $IPPANG_ROOT is outside ~/ghiath" ;;
esac

# --- hermes ----------------------------------------------------------------
if [ -e "$HOME/.hermes/profiles/$ENGINEER_NAME" ]; then
	bad "hermes profile '$ENGINEER_NAME' already exists"
else
	ok "hermes profile '$ENGINEER_NAME' is free"
fi
for P in ippang kuli nyai pakprof; do
	[ "$ENGINEER_NAME" = "$P" ] && bad "'$ENGINEER_NAME' is a personal-instance profile"
done
UNIT="hermes-gateway-${ENGINEER_NAME}.service"
[ -e "$HOME/.config/systemd/user/$UNIT" ] && bad "systemd unit $UNIT exists" || ok "systemd unit $UNIT is free"
[ "$PROJECT_PORT_MIN" -le 8645 ] && bad "PROJECT_PORT_MIN overlaps the personal 8642-8645 block" \
	|| ok "project port range $PROJECT_PORT_MIN-$PROJECT_PORT_MAX is clear"

# --- telegram token --------------------------------------------------------
ENG_TOK="$(getenv ENG_TELEGRAM_BOT_TOKEN)"
if [ -z "$ENG_TOK" ]; then
	note "ENG_TELEGRAM_BOT_TOKEN unset - create a new @BotFather bot before provision.sh"
elif [ -f "$HOME/ghiath/.env" ] && grep -qF "$ENG_TOK" "$HOME/ghiath/.env" 2>/dev/null; then
	bad "ENG_TELEGRAM_BOT_TOKEN is the SAME token the personal instance uses."
	bad "  Two pollers on one token make BOTH drop messages. Create a new bot."
else
	ok "ENG_TELEGRAM_BOT_TOKEN is distinct"
fi

# --- other secrets must not be shared --------------------------------------
for K in COUCHDB_PASSWORD N8N_ENCRYPTION_KEY; do
	V="$(getenv "$K")"
	if [ -z "$V" ]; then
		note "$K unset - run ./scripts/gen-secrets.sh"
	elif [ -f "$HOME/ghiath/.env" ] && grep -qF "$V" "$HOME/ghiath/.env" 2>/dev/null; then
		bad "$K is identical to the personal instance's. Separate servers need separate secrets."
	else
		ok "$K is distinct from the personal instance's"
	fi
done

# --- dns hostnames ---------------------------------------------------------
# The DNS zone is the one genuinely shared surface left. Assert the new names
# do not already exist, and that none of them is a production name.
for H in "$COUCH_PUBLIC_HOST" "$N8N_PUBLIC_HOST" "$NTFY_PUBLIC_HOST"; do
	for P in ghiath.id router.ghiath.id couch.ghiath.id ntfy.ghiath.id n8n.ghiath.id hermes.ghiath.id; do
		[ "$H" = "$P" ] && bad "$H is a PRODUCTION hostname - refusing"
	done
	if dig +short "$H" 2>/dev/null | grep -q .; then
		note "$H already resolves - confirm it is yours before adding the Caddy block"
	else
		ok "$H does not resolve yet (add the A record + Caddy block per caddy/Caddyfile.patch.md)"
	fi
done

# --- resources -------------------------------------------------------------
AVAIL="$(free -m 2>/dev/null | awk '/^Mem:/{print $7}')"
if [ -n "$AVAIL" ]; then
	# Measured: the entire ghiath stack is ~1.24 GiB across 9 containers.
	# This stack is comparable (~0.9 GiB: no caddy, one indexer instead of two).
	if [ "$AVAIL" -lt 1600 ]; then
		bad "only ${AVAIL}MB available - this stack needs ~900MB plus headroom"
	else
		ok "${AVAIL}MB available (stack needs ~900MB)"
	fi
fi
DISK="$(df -m / | awk 'NR==2{print $4}')"
[ "${DISK:-0}" -lt 10000 ] && bad "only ${DISK}MB disk free" || ok "${DISK}MB disk free"

echo
if [ "$FAIL" -ne 0 ]; then
	echo "PREFLIGHT FAILED - do not run provision.sh."
	exit 1
fi
echo "PREFLIGHT PASSED - the engineering stack collides with nothing."
