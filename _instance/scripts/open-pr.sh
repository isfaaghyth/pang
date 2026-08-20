#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"

NAME="${1:?usage: open-pr.sh <project-name>}"
PROJ_DIR="$IPPANG_ROOT/$NAME"
NOTE="$ENG_VAULT/$NAME/00-context.md"

[ -d "$PROJ_DIR" ] || { echo "FATAL: no project dir $PROJ_DIR" >&2; exit 1; }
[ -f "$NOTE" ] || { echo "FATAL: no context note $NOTE" >&2; exit 1; }

did()  { printf '    \033[32mdone\033[0m  %s\n' "$1"; }
skip() { printf '    \033[33mskip\033[0m  %s\n' "$1"; }
step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }

step "Opening PR for $NAME"

# Extract Concept
CONCEPT=$(awk '/^## Concept/{flag=1; next} /^##/{flag=0} flag' "$NOTE" | sed -e '/^[[:space:]]*$/d')
FIRST_LINE_CONCEPT=$(echo "$CONCEPT" | head -n 1)

# Extract Acceptance Criteria
AC=$(awk '/^## Acceptance Criteria/{flag=1; next} /^##/{flag=0} flag' "$NOTE" | sed -e '/^[[:space:]]*$/d')

PR_BODY=$(cat <<EOF
## Concept
$CONCEPT

## Acceptance Criteria
$AC
EOF
)

if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    cd "$PROJ_DIR"
    PR_URL=$(gh pr create --title "feat($NAME): $FIRST_LINE_CONCEPT" --body "$PR_BODY" | grep "https://github.com" || echo "local")
    if command -v perl >/dev/null; then
        perl -i -pe "s|^pr_url:.*|pr_url: $PR_URL|" "$NOTE"
    fi
    did "PR opened: $PR_URL"
else
    if command -v perl >/dev/null; then
        perl -i -pe "s|^pr_url:.*|pr_url: local|" "$NOTE"
    fi
    skip "gh CLI not available or authenticated. Set pr_url: local"
fi
