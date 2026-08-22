#!/usr/bin/env bash
#
# cloudflare-route.sh - manage path-based ingress routes for projects.
#
#   ./scripts/cloudflare-route.sh create <projectname> [endpoint|admin|user] [port]
#   ./scripts/cloudflare-route.sh delete <projectname>
#

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

set -a
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"
source "$ROOT/.env" 2>/dev/null || true
set +a

ACTION="${1:?usage: cloudflare-route.sh <create|delete> <projectname> [type] [port]}"
NAME="${2:?usage: cloudflare-route.sh <create|delete> <projectname> [type] [port]}"
TYPE="${3:-user}"
PORT="${4:-8650}"

ENDPOINT_DOMAIN="${PATH_INGRESS_ENDPOINT_DOMAIN:-endpoint.projects.ghiath.id}"
ADMIN_DOMAIN="${PATH_INGRESS_ADMIN_DOMAIN:-admin.projects.ghiath.id}"
USER_DOMAIN="${PATH_INGRESS_USER_DOMAIN:-projects.ghiath.id}"

case "$TYPE" in
	endpoint|backend|api)
		BASE_DOMAIN="$ENDPOINT_DOMAIN"
		PATH_URL="https://$ENDPOINT_DOMAIN/$NAME"
		;;
	admin|fe-admin)
		BASE_DOMAIN="$ADMIN_DOMAIN"
		PATH_URL="https://$ADMIN_DOMAIN/$NAME"
		;;
	user|fe|*)
		BASE_DOMAIN="$USER_DOMAIN"
		PATH_URL="https://$USER_DOMAIN/$NAME"
		;;
esac

case "$ACTION" in
create)
	echo "==> Registering path-based route for $NAME ($TYPE)"
	echo "    Domain:   $BASE_DOMAIN"
	echo "    Path URL: $PATH_URL"
	echo "    Upstream: 127.0.0.1:$PORT"

	# Write or update local caddy ingress snippet if Caddy directory is present
	CADDY_SNIPPETS_DIR="$ROOT/caddy/snippets"
	if [ -d "$CADDY_SNIPPETS_DIR" ]; then
		mkdir -p "$CADDY_SNIPPETS_DIR"
		cat > "$CADDY_SNIPPETS_DIR/${NAME}-${TYPE}.caddy" << CADDYEOF
# Auto-generated path route for $NAME ($TYPE)
$BASE_DOMAIN {
	handle_path /$NAME/* {
		reverse_proxy 127.0.0.1:$PORT
	}
}
CADDYEOF
		echo "    done  wrote Caddy snippet $CADDY_SNIPPETS_DIR/${NAME}-${TYPE}.caddy"
	fi
	;;

delete)
	echo "==> Removing path-based route for $NAME"
	CADDY_SNIPPETS_DIR="$ROOT/caddy/snippets"
	rm -f "$CADDY_SNIPPETS_DIR/${NAME}-"*.caddy 2>/dev/null || true
	echo "    done  removed Caddy snippets for $NAME"
	;;

*)
	echo "FATAL: unknown action '$ACTION'" >&2
	exit 1
	;;
esac
