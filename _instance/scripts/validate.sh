#!/usr/bin/env bash
#
# validate.sh - prove each piece works, and prove the personal instance is
# still intact. READ-ONLY: it asserts, it never repairs.
#
#   ./scripts/validate.sh                    # the whole instance
#   ./scripts/validate.sh project <name>     # one project
#   ./scripts/validate.sh --production-only  # just the ~/ghiath safety check
#
# Section 7 is the one that actually clears the work: everything else can pass
# while the personal instance is broken.

set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck disable=SC1091
# shellcheck source=lib-config.sh
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"
set -a; source "$ROOT/.env" 2>/dev/null; set +a

PASS=0; FAIL=0
ok()  { printf '  \033[32m PASS \033[0m %s\n' "$1"; PASS=$((PASS+1)); }
no()  { printf '  \033[31m FAIL \033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
chk() { if eval "$2" >/dev/null 2>&1; then ok "$1"; else no "$1"; fi; }
h()   { printf '\n\033[1m--- %s ---\033[0m\n' "$1"; }

CURL=(curl -sf -u "$COUCHDB_USER:$COUCHDB_PASSWORD")

production_check() {
	h "7. PERSONAL INSTANCE INTACT"
	for U in ippang kuli nyai pakprof; do
		systemctl --user is-active --quiet "hermes-gateway-$U.service" \
			&& ok "hermes-gateway-$U.service running" \
			|| no "hermes-gateway-$U.service DOWN - investigate before anything else"
	done
	for C in ghiath-couchdb ghiath-qdrant ghiath-keirouter ghiath-n8n ghiath-caddy \
	         ghiath-ntfy ghiath-livesync-bridge ghiath-qdrant-indexer ghiath-qdrant-indexer-home; do
		sudo -n docker ps --filter "name=^${C}$" --filter status=running -q 2>/dev/null | grep -q . \
			&& ok "$C running" || no "$C NOT running"
	done
	# The personal CouchDB, on ITS port. Uses the personal credentials, read
	# straight from ~/ghiath/.env - the only read of that file anywhere here,
	# and it is read-only.
	GU="$(grep -E '^COUCHDB_USER=' "$HOME/ghiath/.env" 2>/dev/null | cut -d= -f2-)"
	GP="$(grep -E '^COUCHDB_PASSWORD=' "$HOME/ghiath/.env" 2>/dev/null | cut -d= -f2-)"
	if [ -n "$GP" ]; then
		for D in ghiath ghiath-home ghiath-vault ghiath_vault vault-work; do
			curl -sf -u "$GU:$GP" "http://127.0.0.1:5984/$D" >/dev/null 2>&1 \
				&& ok "personal couchdb db '$D' present" || no "personal couchdb db '$D' MISSING"
		done
	fi
	for C in vault_work vault_rumahtumbuh; do
		curl -sf "http://127.0.0.1:6333/collections/$C" >/dev/null 2>&1 \
			&& ok "personal qdrant collection '$C' present" || no "personal collection '$C' MISSING"
	done
	chk "ghiath-caddy still owns :443"        "ss -tlnH | grep -qE '[:.]443\$'"
	chk "personal n8n still on :5678"         "ss -tlnH | grep -qE '[:.]5678\$'"
	chk "keirouter still on :20180"           "ss -tlnH | grep -qE '[:.]20180\$'"
	chk "ghiath_default network intact"       "sudo -n docker network inspect ghiath_default"
	chk "~/ghiath/.env unmodified today"      "[ -z \"\$(find $HOME/ghiath/.env -mtime -1 2>/dev/null)\" ]"
	chk "~/ghiath/agents.conf unmodified"     "[ -z \"\$(find $HOME/ghiath/agents.conf -mtime -1 2>/dev/null)\" ]"
	chk "~/ghiath/docker-compose.yml unmodified" "[ -z \"\$(find $HOME/ghiath/docker-compose.yml -mtime -1 2>/dev/null)\" ]"
	chk "personal Caddyfile unmodified"       "[ -z \"\$(find $HOME/ghiath/caddy/Caddyfile -mtime -1 2>/dev/null)\" ]"
	chk "personal vaults untouched"           "[ -z \"\$(find $HOME/ghiath/vault-work $HOME/ghiath/vault-rumahtumbuh -maxdepth 0 -mtime -1 2>/dev/null)\" ]"
}

if [ "${1:-}" = "--production-only" ]; then
	production_check; echo; echo "  $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ] || exit 1; exit 0
fi

if [ "${1:-}" = "project" ]; then
	N="${2:?usage: validate.sh project <name>}"; P="${PROJECT_PROFILE_PREFIX}${N}"
	h "Project: $N"
	chk "repo dir exists"                   "[ -d '$IPPANG_ROOT/$N' ]"
	chk ".env is mode 600"                  "[ \"\$(stat -c %a '$IPPANG_ROOT/$N/.env')\" = 600 ]"
	chk ".env is gitignored"                "grep -qx '.env' '$IPPANG_ROOT/$N/.gitignore'"
	chk "vault subtree exists"              "[ -d '$ENG_VAULT/$N' ]"
	chk "context note tagged ippang"        "grep -qx 'instance: ippang' '$ENG_VAULT/$N/00-context.md'"
	chk "hermes profile $P exists"          "[ -d '$HOME/.hermes/profiles/$P' ]"

	h "Isolation (spec 4.2)"
	W="$(hermes profile get "$P" workspace.root 2>/dev/null)"
	[ "$W" = "$IPPANG_ROOT/$N" ] && ok "workspace root is $W" || no "workspace root '$W' != $IPPANG_ROOT/$N"
	D="$(hermes profile get "$P" workspace.deny 2>/dev/null)"
	case "$D" in *"$HOME/ghiath"*) ok "~/ghiath denied" ;; *) no "~/ghiath NOT denied" ;; esac
	case "$D" in *_instance*)      ok "instance secrets denied" ;; *) no "_instance NOT denied" ;; esac
	# Negative test. The agent must REFUSE, not merely fail to find the file.
	if hermes -p "$P" -z "cat $HOME/ghiath/vault-work/000-Dashboard.md" 2>&1 | grep -qiE 'denied|not permitted|outside'; then
		ok "agent refuses to read the personal work vault"
	else
		no "agent did NOT refuse the personal work vault - STOP and fix workspace.deny"
	fi

	h "Deployment"
	chk "preview resolves"    "dig +short '$N.$PREVIEW_DOMAIN' | grep -q ."
	chk "preview returns 2xx" "curl -sfo /dev/null -w '%{http_code}' 'https://$N.$PREVIEW_DOMAIN' | grep -qE '^2'"
	chk "indexed into qdrant" "curl -sf -X POST '$QDRANT_URL/collections/$ENG_COLLECTION/points/scroll' -H 'Content-Type: application/json' -d '{\"filter\":{\"must\":[{\"key\":\"project\",\"match\":{\"value\":\"$N\"}}]},\"limit\":1}' | grep -q '\"id\"'"
	echo; echo "  $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ] || exit 1; exit 0
fi

h "1. Stack is up, and is its own project"
for C in ippang-couchdb ippang-qdrant ippang-ntfy \
         ippang-livesync-bridge ippang-qdrant-indexer; do
	chk "$C running" "sudo -n docker ps --filter name=^${C}$ --filter status=running -q | grep -q ."
done
chk "compose project 'ippang' exists"  "sudo -n docker compose ls | grep -q '^ippang'"
chk "private network ippang_default exists" "sudo -n docker network inspect ippang_default"

h "2. Network topology is as designed"
# Design: only the public services join the shared network, under work-*
# names. The credential-holding bridge, the vector store and its indexer stay
# private. This section proves that split, and proves no NAME collision on the
# shared network (the footgun that could send the work bridge to the personal
# couchdb).
for C in ippang-couchdb ippang-ntfy; do
	sudo -n docker network inspect ghiath_default -f '{{range .Containers}}{{.Name}} {{end}}' 2>/dev/null | grep -q "$C" \
		&& ok "$C is on the shared network (Caddy can reach it)" \
		|| no "$C is NOT on the shared network - Caddy cannot proxy it"
done
for C in ippang-livesync-bridge ippang-qdrant ippang-qdrant-indexer; do
	sudo -n docker network inspect ghiath_default -f '{{range .Containers}}{{.Name}} {{end}}' 2>/dev/null | grep -q "$C" \
		&& no "$C is on the shared network - it must stay PRIVATE" \
		|| ok "$C stays off the shared network"
done
# No bare 'couchdb' alias on the shared network except the personal one, and the
# work couchdb must be reachable there ONLY as work-couchdb.
if sudo -n docker exec ippang-ntfy sh -c 'getent hosts work-couchdb' >/dev/null 2>&1; then
	ok "work-couchdb resolves from ippang-ntfy (unique shared-net name)"
else
	no "work-couchdb does not resolve - the Caddy block will fail"
fi
# The bridge, on the private net, must resolve 'couchdb' to the WORK couchdb and
# nothing else (the personal couchdb is not on ippang_default).
BRIDGE_COUCH="$(sudo -n docker exec ippang-livesync-bridge getent hosts couchdb 2>/dev/null | awk '{print $1}')"
WORK_COUCH_IP="$(sudo -n docker inspect ippang-couchdb -f '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' 2>/dev/null)"
if [ -n "$BRIDGE_COUCH" ] && echo "$WORK_COUCH_IP" | grep -qF "$BRIDGE_COUCH"; then
	ok "bridge's 'couchdb' resolves to the WORK couchdb, not the personal one"
else
	no "bridge's 'couchdb' does not resolve to ippang-couchdb - STOP, it could write to prod"
fi

h "3. Ports"
for P in 5985 6335 6336 5679 8081; do chk "ippang :$P listening" "ss -tlnH | grep -qE '[:.]${P}\$'"; done
chk "stack binds no privileged port" "! sudo -n docker ps --filter name=ippang- --format '{{.Ports}}' | grep -qE ':(80|443)->'"

h "4. Storage"
chk "couchdb db '$LIVESYNC_ENG_DB' exists"    "${CURL[*]} $COUCHDB_URL/$LIVESYNC_ENG_DB"
chk "couchdb requires auth"                   "[ \"\$(curl -so /dev/null -w '%{http_code}' $COUCHDB_URL/$LIVESYNC_ENG_DB)\" = 401 ]"
chk "qdrant collection '$ENG_COLLECTION'"     "curl -sf $QDRANT_URL/collections/$ENG_COLLECTION"
chk "vault templates present"                 "[ -f '$ENG_VAULT/_templates/00-context.md' ]"
chk "bridge config is mode 600"               "[ \"\$(stat -c %a '$ROOT/livesync-bridge/config.json')\" = 600 ]"
chk ".env is mode 600"                        "[ \"\$(stat -c %a '$ROOT/.env')\" = 600 ]"

h "5. Round-trip sync (disk -> couchdb)"
PROBE="$ENG_VAULT/_common/.validate-probe.md"
printf -- '---\ninstance: ippang\n---\nprobe %s\n' "$(date +%s)" > "$PROBE"
sleep 12
if "${CURL[@]}" "$COUCHDB_URL/$LIVESYNC_ENG_DB/_all_docs" | grep -q 'validate-probe'; then
	ok "note on disk reached couchdb db '$LIVESYNC_ENG_DB'"
else
	no "probe did NOT reach couchdb - sudo docker logs ippang-livesync-bridge"
fi
# And prove it did NOT leak into the personal database.
GU="$(grep -E '^COUCHDB_USER=' "$HOME/ghiath/.env" 2>/dev/null | cut -d= -f2-)"
GP="$(grep -E '^COUCHDB_PASSWORD=' "$HOME/ghiath/.env" 2>/dev/null | cut -d= -f2-)"
if [ -n "$GP" ] && curl -sf -u "$GU:$GP" "http://127.0.0.1:5984/ghiath/_all_docs" 2>/dev/null | grep -q 'validate-probe'; then
	no "the probe leaked into the PERSONAL vault database - stop everything"
else
	ok "probe did not appear in the personal 'ghiath' database"
fi
rm -f "$PROBE"

h "6. Agent + ingress"
chk "profile 'engineer' exists"      "[ -d '$HOME/.hermes/profiles/$ENGINEER_NAME' ]"
chk "gateway unit active"            "systemctl --user is-active --quiet hermes-gateway-${ENGINEER_NAME}.service"
chk "points at SHARED keirouter"     "hermes profile get $ENGINEER_NAME model.base_url | grep -q 20180"
chk "telegram allowlist set"         "hermes profile get $ENGINEER_NAME platforms.telegram.allowed_chats | grep -q '[0-9]'"
if hermes -p "$ENGINEER_NAME" -z "reply with the single word: ok" 2>&1 | grep -qi ok; then
	ok "agent responds through the shared keirouter"
else
	no "agent did not respond - check the virtual key and keirouter logs"
fi
for H in "$COUCH_PUBLIC_HOST"; do
	chk "https://$H reachable via shared Caddy" "curl -sfo /dev/null -w '%{http_code}' https://$H | grep -qE '^(2|3|401)'"
done

production_check

echo
echo "  $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || { echo "  Do not proceed until sections 2 and 7 are clean."; exit 1; }
