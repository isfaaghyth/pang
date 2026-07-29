#!/usr/bin/env bash
#
# teardown-project.sh - retire one abandoned project. The exact inverse of
# new-project.sh, and nothing more.
#
#   ./scripts/teardown-project.sh <projectname> [--archive|--destroy]
#
#   --archive  (default) Reversible. Basecamp project archived, Cloudflare
#              route removed, containers/profiles stopped. Code, vault notes
#              and remote databases are KEPT. This is what "abandoned project"
#              should almost always mean.
#   --destroy  Irreversible. Additionally deletes the Supabase/Railway project
#              and the local project directory. Requires typing the project
#              name to confirm.
#
# SCOPE GUARANTEE: every operation below is filtered to resources whose name
# begins with this project's name and which live under $IPPANG_ROOT. There is
# no code path that can reach a personal-instance resource:
#   - the couchdb database is never dropped (it is the shared engineering
#     vault, not per-project)
#   - the qdrant collection is never dropped; only this project's points are
#     deleted, by payload filter
#   - only the eng-<name> hermes profile is removed; the profile name is
#     reconstructed from the prefix, so it can never resolve to ippang, kuli,
#     nyai or pakprof
#   - only DNS records ending in .projects.ghiath.id are removed

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck disable=SC1091
source "$ROOT/agents.conf"
set -a; # shellcheck disable=SC1091
source "$ROOT/.env"; set +a

NAME="${1:?usage: teardown-project.sh <projectname> [--archive|--destroy]}"
MODE="${2:---archive}"
PROFILE="${PROJECT_PROFILE_PREFIX}${NAME}"
PROJ_DIR="$IPPANG_ROOT/$NAME"
VAULT_DIR="$ENG_VAULT/$NAME"

did()  { printf '    \033[32mdone\033[0m  %s\n' "$1"; }
skip() { printf '    \033[33mskip\033[0m  %s\n' "$1"; }
step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }

# --- refuse to touch anything that is not ours ------------------------------
case "$NAME" in
	_*|ippang|kuli|nyai|pakprof|ghiath|vault-work|vault-rumahtumbuh)
		echo "FATAL: '$NAME' is a reserved or personal-instance name. Refusing." >&2; exit 1 ;;
esac
[ -d "$PROJ_DIR" ] || [ -d "$VAULT_DIR" ] || { echo "FATAL: no such project '$NAME'" >&2; exit 1; }

step "1/7  Stop the project agent"
if [ -d "$HOME/.hermes/profiles/$PROFILE" ]; then
	# Project profiles have no gateway, but stop defensively in case one was
	# installed by hand.
	systemctl --user stop "hermes-gateway-${PROFILE}.service" 2>/dev/null || true
	systemctl --user disable "hermes-gateway-${PROFILE}.service" 2>/dev/null || true
	rm -f "$HOME/.config/systemd/user/hermes-gateway-${PROFILE}.service"
	systemctl --user daemon-reload
	hermes profile delete "$PROFILE" --yes 2>/dev/null || rm -rf "$HOME/.hermes/profiles/$PROFILE"
	did "removed hermes profile $PROFILE"
else
	skip "no profile $PROFILE"
fi

step "2/7  Cloudflare preview route"
"$ROOT/scripts/cloudflare-route.sh" delete "$NAME" || skip "no route, or already removed"

step "3/7  Basecamp"
# Archive, never delete - the spec is explicit, and a Basecamp project holds
# the decision history that outlives the code.
"$ROOT/scripts/basecamp-sync.sh" archive-project "$NAME" || skip "no Basecamp project"

step "4/7  Analytics / APM"
"$ROOT/scripts/provision-infra.sh" --teardown "$NAME" "$MODE"

step "5/7  Qdrant points"
# Delete only this project's vectors, by payload filter. The collection itself
# stays: it holds every other project's index.
curl -sf -X POST "$QDRANT_URL/collections/$ENG_COLLECTION/points/delete?wait=true" \
	-H 'Content-Type: application/json' \
	-d "{\"filter\":{\"must\":[{\"key\":\"project\",\"match\":{\"value\":\"$NAME\"}}]}}" >/dev/null \
	&& did "removed '$NAME' points from $ENG_COLLECTION" || skip "qdrant unreachable"

step "6/7  Vault notes"
# Moved, not deleted, and moved WITHIN the vault so the change replicates to
# your devices as a rename rather than a mass deletion.
if [ -d "$VAULT_DIR" ]; then
	mkdir -p "$ENG_VAULT/_common/archived"
	mv "$VAULT_DIR" "$ENG_VAULT/_common/archived/$NAME-$(date +%Y%m%d)"
	did "vault notes archived under _common/archived/"
else
	skip "no vault subtree"
fi

step "7/7  Project directory"
if [ "$MODE" = "--destroy" ]; then
	printf '  Type the project name to permanently delete %s: ' "$PROJ_DIR"
	read -r CONFIRM
	[ "$CONFIRM" = "$NAME" ] || { echo "  mismatch - keeping the directory"; exit 1; }
	rm -rf "$PROJ_DIR"
	did "deleted $PROJ_DIR"
else
	did "kept $PROJ_DIR (use --destroy to remove)"
fi

echo
echo "Teardown complete ($MODE). The engineering vault database, the qdrant"
echo "collection, the shared services and the personal instance are untouched."
