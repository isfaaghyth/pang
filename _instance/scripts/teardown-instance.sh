#!/usr/bin/env bash
#
# teardown-instance.sh - remove the ENTIRE engineering instance.
# The inverse of provision.sh, and nothing more.
#
#   ./scripts/teardown-instance.sh [--keep-data]
#
# Every docker command is pinned with --project-name ippang, so there is no
# code path that reaches a ghiath container, network or volume. The personal
# instance keeps running throughout; validate.sh section 6 is run at the end to
# prove it.

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck source=lib-config.sh
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"

KEEP="${1:-}"
did() { printf '    \033[32mdone\033[0m  %s\n' "$1"; }

echo "This removes the ippang instance only. ~/ghiath is not touched."
printf "Type 'ippang' to confirm: "; read -r C
[ "$C" = "ippang" ] || { echo "aborted"; exit 1; }

# 1. Project agents, then the orchestrator.
for P in $(ls ~/.hermes/profiles/ 2>/dev/null | grep "^${PROJECT_PROFILE_PREFIX}" || true); do
	hermes profile delete "$P" --yes 2>/dev/null || rm -rf "$HOME/.hermes/profiles/$P"
	did "removed project profile $P"
done
systemctl --user disable --now "hermes-gateway-${ENGINEER_NAME}.service" 2>/dev/null || true
rm -f "$HOME/.config/systemd/user/hermes-gateway-${ENGINEER_NAME}.service"
systemctl --user daemon-reload
hermes profile delete "$ENGINEER_NAME" --yes 2>/dev/null || rm -rf "$HOME/.hermes/profiles/$ENGINEER_NAME"
did "removed profile $ENGINEER_NAME and its gateway unit"

# 2. The stack. --project-name is what scopes this; without it, compose could
#    resolve a different project from the environment.
if [ "$KEEP" = "--keep-data" ]; then
	sudo docker compose --project-name "$COMPOSE_PROJECT_NAME" -f "$ROOT/docker-compose.yml" down
	did "containers + network removed; ./data kept"
else
	sudo docker compose --project-name "$COMPOSE_PROJECT_NAME" -f "$ROOT/docker-compose.yml" down -v
	did "containers + network + anonymous volumes removed"
	echo "    note  bind-mounted ./data/ is still on disk. Remove by hand if intended:"
	echo "          sudo rm -rf $ROOT/data"
fi

# 3. Images built by this instance only. ghiath-livesync-bridge is NOT removed:
#    it belongs to the personal stack, which is still using it.
sudo docker image rm ippang-qdrant-indexer 2>/dev/null && did "removed ippang-qdrant-indexer image" || true

echo
echo "Instance removed. Still to do by hand, deliberately not automated:"
echo "  - remove the *.work.ghiath.id Caddy blocks from ~/ghiath/caddy/Caddyfile,"
echo "    then: sudo docker exec ghiath-caddy caddy reload --config /etc/caddy/Caddyfile"
echo "  - remove couch.work / ntfy.work DNS records"
echo "  - revoke the 'ippang-eng' keirouter virtual key"
echo "  - delete the @BotFather bot"
echo
echo "Verifying the personal instance survived:"
"$ROOT/scripts/validate.sh" --production-only || true
