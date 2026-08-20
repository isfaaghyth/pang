#!/usr/bin/env bash
#
# cloudflare-route.sh - create/delete a preview route for one project.
#
#   ./scripts/cloudflare-route.sh create <projectname>
#   ./scripts/cloudflare-route.sh delete <projectname>
#
# ---------------------------------------------------------------------------
# THE FENCE
# ---------------------------------------------------------------------------
# ghiath.id is a SHARED zone. The personal instance depends on these records:
#
#     ghiath.id          A  43.159.42.70   (Caddy: "hello world")
#     router.ghiath.id   A  43.159.42.70   (KeiRouter dashboard + /v1 API)
#     couch.ghiath.id    A  43.159.42.70   (CouchDB — every device syncs here)
#     ntfy.ghiath.id     A  43.159.42.70   (reminder alarms on both phones)
#     n8n.ghiath.id      A  43.159.42.70
#     hermes.ghiath.id   A  43.159.42.70
#
# Deleting or repointing any one of them breaks the household setup — losing
# couch.ghiath.id stops vault sync on your wife's phone with no error message.
#
# So this script refuses to touch any name that is not exactly
# <label>.projects.ghiath.id. The check is on the FULL record name and is
# applied to the record fetched back from the API, not to the argument, so a
# crafted or mistyped project name cannot smuggle a different target through.

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck disable=SC1091
# shellcheck source=lib-config.sh
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"
set -a; # shellcheck disable=SC1091
source "$ROOT/.env"; set +a

ACTION="${1:?usage: cloudflare-route.sh <create|delete> <projectname>}"
NAME="${2:?usage: cloudflare-route.sh <create|delete> <projectname>}"
FQDN="${NAME}.${PREVIEW_DOMAIN}"
API="https://api.cloudflare.com/client/v4"
AUTH=(-H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" -H "Content-Type: application/json")

# --- fence -----------------------------------------------------------------
assert_ours() {
	local fqdn="$1"
	case "$fqdn" in
		*.".$PREVIEW_DOMAIN"|"$PREVIEW_DOMAIN") ;;
	esac
	# Must end in .projects.ghiath.id AND have exactly one label in front of it.
	if [ "$fqdn" != "${fqdn%.$PREVIEW_DOMAIN}.$PREVIEW_DOMAIN" ]; then
		echo "FATAL: '$fqdn' is not under $PREVIEW_DOMAIN. Refusing." >&2; exit 1
	fi
	local label="${fqdn%.$PREVIEW_DOMAIN}"
	if ! printf '%s' "$label" | grep -qE '^[a-z0-9]([a-z0-9-]{0,38}[a-z0-9])?$'; then
		echo "FATAL: '$label' is not a single valid DNS label. Refusing." >&2; exit 1
	fi
	# Belt and braces: name the protected records explicitly.
	for P in ghiath.id router.ghiath.id couch.ghiath.id ntfy.ghiath.id n8n.ghiath.id hermes.ghiath.id; do
		if [ "$fqdn" = "$P" ]; then
			echo "FATAL: '$fqdn' is a production record for the personal instance. Refusing." >&2; exit 1
		fi
	done
}
assert_ours "$FQDN"

case "$ACTION" in
create)
	# Idempotent: look for the record first.
	EXISTING="$(curl -sf "${AUTH[@]}" "$API/zones/$CLOUDFLARE_ZONE_ID/dns_records?name=$FQDN" \
		| python3 -c 'import json,sys; r=json.load(sys.stdin)["result"]; print(r[0]["id"] if r else "")')"
	if [ -n "$EXISTING" ]; then
		echo "    skip  DNS record $FQDN already exists ($EXISTING)"
	else
		curl -sf -X POST "${AUTH[@]}" "$API/zones/$CLOUDFLARE_ZONE_ID/dns_records" \
			-d "$(printf '{"type":"CNAME","name":"%s","content":"%s.workers.dev","proxied":true,"comment":"ippang instance - project %s"}' \
			      "$FQDN" "$NAME" "$NAME")" >/dev/null
		echo "    done  created CNAME $FQDN (proxied)"
	fi

	# Worker route. Also idempotent.
	if curl -sf "${AUTH[@]}" "$API/zones/$CLOUDFLARE_ZONE_ID/workers/routes" \
	   | grep -q "\"pattern\":\"$FQDN/\*\""; then
		echo "    skip  worker route for $FQDN already exists"
	else
		curl -sf -X POST "${AUTH[@]}" "$API/zones/$CLOUDFLARE_ZONE_ID/workers/routes" \
			-d "$(printf '{"pattern":"%s/*","script":"%s"}' "$FQDN" "$NAME")" >/dev/null
		echo "    done  worker route $FQDN/* -> $NAME"
	fi
	;;

delete)
	# Re-fetch the record and re-assert on the name the API returns, so we
	# delete what we verified rather than what we were told.
	REC="$(curl -sf "${AUTH[@]}" "$API/zones/$CLOUDFLARE_ZONE_ID/dns_records?name=$FQDN" \
		| python3 -c 'import json,sys; r=json.load(sys.stdin)["result"]; print(f"{r[0][\"id\"]} {r[0][\"name\"]}" if r else "")')"
	if [ -z "$REC" ]; then
		echo "    skip  no DNS record for $FQDN"
	else
		REC_ID="${REC%% *}"; REC_NAME="${REC##* }"
		assert_ours "$REC_NAME"
		curl -sf -X DELETE "${AUTH[@]}" "$API/zones/$CLOUDFLARE_ZONE_ID/dns_records/$REC_ID" >/dev/null
		echo "    done  deleted DNS record $REC_NAME"
	fi

	RID="$(curl -sf "${AUTH[@]}" "$API/zones/$CLOUDFLARE_ZONE_ID/workers/routes" \
		| python3 -c "import json,sys; r=[x for x in json.load(sys.stdin)['result'] if x['pattern']=='$FQDN/*']; print(r[0]['id'] if r else '')")"
	if [ -n "$RID" ]; then
		curl -sf -X DELETE "${AUTH[@]}" "$API/zones/$CLOUDFLARE_ZONE_ID/workers/routes/$RID" >/dev/null
		echo "    done  deleted worker route $FQDN/*"
	fi

	# The Worker script itself is deleted only on --destroy; keeping it makes
	# an accidental teardown recoverable by re-adding the route.
	;;
*) echo "FATAL: unknown action '$ACTION'" >&2; exit 1 ;;
esac
