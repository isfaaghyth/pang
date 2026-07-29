#!/usr/bin/env bash
#
# n8n-import.sh - import this instance's workflows into the IPPANG n8n.
# Idempotent: matches on exact workflow name and updates in place.
#
# Under full isolation this talks to 127.0.0.1:5679 (the ippang n8n), never
# :5678. The name-prefix and tag scheme the shared-n8n design needed is gone:
# there is nothing else in this n8n to collide with. The `[ippang] ` prefix is
# kept purely as a human label.

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
source "$ROOT/agents.conf"
set -a; source "$ROOT/.env"; set +a

case "$N8N_BASE_URL" in
	*:5678*) echo "FATAL: $N8N_BASE_URL is the PERSONAL n8n. Refusing." >&2; exit 1 ;;
	*:5679*) ;;
	*) echo "FATAL: unexpected n8n host '$N8N_BASE_URL'. Refusing." >&2; exit 1 ;;
esac

API="$N8N_BASE_URL/api/v1"
H=(-H "X-N8N-API-KEY: $N8N_API_KEY" -H "Content-Type: application/json")
[ -n "${N8N_API_KEY:-}" ] || { echo "FATAL: N8N_API_KEY unset in .env" >&2; exit 1; }

ALL="$(curl -sf "${H[@]}" "$API/workflows")" || {
	echo "FATAL: cannot reach the ippang n8n at $API" >&2
	echo "       Has the owner account been created and an API key issued?" >&2
	exit 1; }

# Sanity: this must NOT be the personal n8n. If those workflow names show up,
# the URL or a port-forward is wrong.
if echo "$ALL" | grep -qE 'Ghiath Router|Ghiath Reminder Ack'; then
	echo "FATAL: found personal-instance workflows here. Wrong n8n. Aborting." >&2; exit 1
fi

for F in "$ROOT"/n8n-workflows/*.json; do
	NAME="$(python3 -c "import json;print(json.load(open('$F'))['name'])")"
	ID="$(echo "$ALL" | python3 -c "
import json,sys
d=json.load(sys.stdin); ws=d.get('data',d)
print(next((w['id'] for w in ws if w['name']=='''$NAME'''),''))")"
	if [ -n "$ID" ]; then
		curl -sf -X PUT "${H[@]}" "$API/workflows/$ID" --data-binary "@$F" >/dev/null
		echo "    done  updated '$NAME' ($ID)"
	else
		NEW="$(curl -sf -X POST "${H[@]}" "$API/workflows" --data-binary "@$F")"
		echo "    done  created '$NAME' ($(echo "$NEW" | python3 -c 'import json,sys;print(json.load(sys.stdin)["id"])'))"
	fi
done

echo "    note  imported INACTIVE. Activate in the UI after validate.sh passes,"
echo "          so a half-configured trigger cannot fire."
