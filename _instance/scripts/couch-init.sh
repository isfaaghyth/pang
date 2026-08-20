#!/usr/bin/env bash
#
# couch-init.sh - configure THIS INSTANCE'S CouchDB for Obsidian LiveSync.
# Idempotent.
#
# Scoped by construction: HOST is read from agents.conf ($COUCHDB_URL =
# 127.0.0.1:5985) and the script refuses to run against 5984. It is a near-copy
# of ~/ghiath/scripts/couch-init.sh, duplicated rather than reused precisely so
# that a future edit to the personal instance's copy cannot change what runs
# against this server.

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck source=lib-config.sh
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"
getenv() { { grep -E "^$1=" "$ROOT/.env" || true; } | head -n1 | cut -d= -f2- | sed -e "s/^['\"]//" -e "s/['\"]\$//"; }
CU="$(getenv COUCHDB_USER)"; CP="$(getenv COUCHDB_PASSWORD)"
HOST="$COUCHDB_URL"
AUTH=(-u "$CU:$CP")

# The guard that makes this safe to have on disk at all.
case "$HOST" in
	*:5984*) echo "FATAL: $HOST is the PERSONAL instance's CouchDB. Refusing." >&2; exit 1 ;;
	*:5985*) ;;
	*) echo "FATAL: unexpected CouchDB host '$HOST'. Refusing." >&2; exit 1 ;;
esac
echo "    init  $HOST (ippang couchdb)"

# Docker binds the port the instant the container starts, long before CouchDB
# answers - and on a fresh data dir it must build its system databases first.
# Without this wait the first PUT dies with "Connection reset by peer".
#
# CRITICAL: poll /_up WITHOUT auth. On a fresh boot the admin credential is not
# loaded for the first second or two, so authed probes return 401; CouchDB 3.4's
# brute-force lockout ([chttpd_auth_lockout] mode=enforce) locks the account
# after a few failures and then every request 403s - the init hangs forever.
# /_up is a health endpoint that does not require auth, so polling it bare waits
# safely. A short warmup sleep further avoids racing the admin setup.
sleep 5
tries=60
until [ "$(curl -s -o /dev/null -w '%{http_code}' "$HOST/_up" 2>/dev/null || echo 000)" = "200" ]; do
	tries=$((tries-1))
	[ "$tries" -le 0 ] && { echo "    TIMEOUT: couchdb not ready. sudo docker logs ippang-couchdb --tail 50" >&2; exit 1; }
	sleep 2
done
echo "    done  couchdb is up"

curl -fsS "${AUTH[@]}" -X POST "$HOST/_cluster_setup" \
	-H 'Content-Type: application/json' -d '{"action":"enable_single_node"}' >/dev/null 2>&1 || true

put() { curl -fsS "${AUTH[@]}" -X PUT "$HOST/_node/_local/_config/$1" -d "$2" >/dev/null && echo "    done  $1 = $2"; }
put chttpd/require_valid_user '"true"'
put chttpd_auth/require_valid_user '"true"'
put httpd/WWW-Authenticate '"Basic realm=\"couchdb\""'
put httpd/enable_cors '"true"'
put cors/credentials '"true"'
put cors/origins '"app://obsidian.md,capacitor://localhost,http://localhost"'
put cors/methods '"GET, PUT, POST, HEAD, DELETE"'
put cors/headers '"accept, authorization, content-type, origin, referer"'
put chttpd/max_http_request_size '"4294967296"'

for db in _users _replicator; do
	curl -fsS "${AUTH[@]}" -X PUT "$HOST/$db" >/dev/null 2>&1 || true
done

# Neither the LiveSync plugin nor livesync-bridge creates the vault database:
# the bridge probes, gets a 404, and retries forever.
code=$(curl -s -o /dev/null -w '%{http_code}' "${AUTH[@]}" -X PUT "$HOST/$LIVESYNC_ENG_DB")
case "$code" in
	201|202) echo "    done  created database $LIVESYNC_ENG_DB" ;;
	412)     echo "    skip  database $LIVESYNC_ENG_DB exists" ;;
	*)       echo "    WARN  could not create $LIVESYNC_ENG_DB (HTTP $code)" >&2 ;;
esac
curl -fsS "${AUTH[@]}" -X PUT "$HOST/$LIVESYNC_ENG_DB/_revs_limit" -d '1000' >/dev/null 2>&1 || true

echo "    note  LiveSync plugin: https://$COUCH_PUBLIC_HOST  db '$LIVESYNC_ENG_DB'"
