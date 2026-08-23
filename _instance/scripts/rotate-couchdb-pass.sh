#!/usr/bin/env bash
# rotate-couchdb-pass.sh - safely rotate CouchDB password and update dependent services.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Load configuration
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"

if [[ -f "$ROOT/.env" ]]; then
  source "$ROOT/.env"
fi

OLD_PASS="${COUCHDB_PASSWORD:-}"
NEW_PASS="${1:-}"

if [[ -z "$NEW_PASS" ]]; then
  NEW_PASS="$(openssl rand -hex 16)"
  echo "==> Generated new secure random CouchDB password"
fi

if [[ -z "$OLD_PASS" ]]; then
  echo "Error: Current COUCHDB_PASSWORD not found in .env" >&2
  exit 1
fi

echo "==> Updating CouchDB admin password inside CouchDB server"
curl -s -f -X PUT "http://admin:${OLD_PASS}@127.0.0.1:5985/_node/_local/_config/admins/admin" \
  -H "Content-Type: application/json" \
  -d "\"${NEW_PASS}\"" >/dev/null

echo "==> Updating COUCHDB_PASSWORD in _instance/.env"
perl -i -pe "s/^COUCHDB_PASSWORD=.*/COUCHDB_PASSWORD=${NEW_PASS}/" "$ROOT/.env"

echo "==> Updating livesync-bridge config.json"
BRIDGE_CFG="$ROOT/livesync-bridge/config.json"
if [[ -f "$BRIDGE_CFG" ]]; then
  python3 -c "
import json
p = '$BRIDGE_CFG'
with open(p, 'r') as f:
    cfg = json.load(f)
for peer in cfg.get('peers', []):
    if peer.get('type') == 'couchdb':
        peer['password'] = '$NEW_PASS'
with open(p, 'w') as f:
    json.dump(cfg, f, indent=2)
"
fi

echo "==> Restarting ippang-couchdb and ippang-livesync-bridge containers"
if command -v docker >/dev/null; then
  sudo docker restart ippang-couchdb ippang-livesync-bridge >/dev/null || true
fi

echo "==> Verifying new CouchDB password"
sleep 3
if curl -s -f -u "admin:${NEW_PASS}" "http://127.0.0.1:5985/_all_dbs" >/dev/null; then
  echo "SUCCESS: CouchDB password successfully rotated and verified!"
  echo "New Password: ${NEW_PASS}"
else
  echo "Error: Verification failed for new password" >&2
  exit 1
fi
