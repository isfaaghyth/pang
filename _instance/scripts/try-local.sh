#!/usr/bin/env bash
#
# try-local.sh - drive the agentic loop once, locally, watching each stage.
#
#   ./scripts/try-local.sh [projectname]
#
# Creates a backlog note, flips it to in-progress (the trigger), then either
# lets the Telegram gateway pick it up (if installed) or shows you the exact
# one-shot command to run the engineer headless. No cron needed - this IS the
# manual version of what project-tick.py does every minute.

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck source=lib-config.sh
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"
set -a; source "$ROOT/.env"; set +a

NAME="${1:-trydemo}"
NOTE="$ENG_VAULT/$NAME/00-context.md"

step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }

step "1. Create a project note at status: backlog"
mkdir -p "$ENG_VAULT/$NAME"
if [ ! -f "$NOTE" ]; then
	sed -e "s/__PROJECT__/$NAME/g" -e 's/__PLATFORM__/android/g' \
	    -e 's/__PORT__/8650/g' -e "s/__DATE__/$(date +%Y-%m-%dT%H:%M:%S%z)/g" \
	    "$ENG_VAULT/_templates/00-context.md" > "$NOTE"
	echo "   wrote $NOTE"
else
	echo "   $NOTE exists"
fi

step "2. Fire the trigger: backlog -> in-progress"
# macOS sed needs the empty-string -i argument.
sed -i '' 's/^status: backlog/status: in-progress/' "$NOTE"
grep -m1 '^status:' "$NOTE"

step "3. Dispatch"
if hermes profile get "$ENGINEER_NAME" platforms.telegram.bot_token >/dev/null 2>&1 \
   && [ -n "$(hermes profile get "$ENGINEER_NAME" platforms.telegram.bot_token 2>/dev/null)" ]; then
	# Gateway path: let project-tick.py fire it (or run it once now).
	IPPANG_ROOT="$IPPANG_ROOT" python3 "$ROOT/hermes-cron/project-tick.py"
	echo "   dispatched via tick -> watch your Telegram chat for the platform question."
	echo "   logs: tail -f ~/.hermes/ippang-spawn.log"
else
	# Headless path: show the exact one-shot the tick would run.
	cat <<EOF
   No Telegram gateway, so run the engineer headless (this is what the tick does):

   hermes -p $ENGINEER_NAME -z "Project '$NAME' just moved to in-progress. Note: $NOTE
   Read it, then tell me the target platform you'd scaffold and the exact
   new-project.sh command you'd run. Do not create anything yet."

   That proves the model, soul and android skill load. When you're ready to let
   it actually build, register the cron tick:
     ./scripts/seed-cron.sh
     hermes cron create '* * * * *' --no-agent --script project-tick.py --deliver telegram --name ippang-projects
EOF
fi
