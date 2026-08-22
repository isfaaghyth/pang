#!/usr/bin/env bash
#
# promote-to-feature.sh - create an isolated feature branch and worktree
# for parallel feature development within a single project.
#
#   ./scripts/promote-to-feature.sh <project> <feature-name>
#
# This enables the `granularity: feature` mode from the spec. When a project
# uses feature-level granularity, each feature note spawns its own agent
# (eng-<project>-<feature>) with an isolated git worktree, so features can
# be developed in parallel without code conflicts.
#
# Creates:
#   ~/ippang/<project>/.worktrees/<feature>/    git worktree
#   hermes profile eng-<project>-<feature>      scoped to the worktree
#
# Concurrency: PANG_MAX_CONCURRENT_FEATURES (default: 3) limits active
# feature agents to prevent token cost spikes.
#
# Ownership: shared layers (design system, core modules) are designated
# read-only for feature agents. Only the primary architecture agent may
# modify them.

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck source=lib-config.sh
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"
# shellcheck source=lib-profile.sh
source "$ROOT/scripts/lib-profile.sh"

NAME="${1:?usage: promote-to-feature.sh <project> <feature-name>}"
FEATURE="${2:?usage: promote-to-feature.sh <project> <feature-name>}"

PROJ_DIR="$IPPANG_ROOT/$NAME"
VAULT_DIR="$ENG_VAULT/$NAME"
WORKTREE_DIR="$PROJ_DIR/.worktrees/$FEATURE"
PROFILE="${PROJECT_PROFILE_PREFIX}${NAME}-${FEATURE}"
BRANCH="feat/${NAME}-${FEATURE}"
MAX_FEATURES="${PANG_MAX_CONCURRENT_FEATURES:-3}"

did()  { printf '    \033[32mdone\033[0m  %s\n' "$1"; }
skip() { printf '    \033[33mskip\033[0m  %s\n' "$1"; }
step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }

# --- validation ------------------------------------------------------------
[ -d "$PROJ_DIR" ] || { echo "FATAL: project dir $PROJ_DIR not found" >&2; exit 1; }
[ -d "$PROJ_DIR/.git" ] || { echo "FATAL: $PROJ_DIR is not a git repo" >&2; exit 1; }

# Feature name validation: same rules as project name (DNS-safe).
if ! printf '%s' "$FEATURE" | grep -qE '^[a-z0-9]([a-z0-9-]{0,38}[a-z0-9])?$'; then
	echo "FATAL: '$FEATURE' is not a valid feature name (lowercase alnum + hyphen, <=40 chars)" >&2; exit 1
fi

# --- concurrency guard -----------------------------------------------------
step "1/4  Concurrency check"
mkdir -p "$PROJ_DIR/.worktrees"
ACTIVE=$(find "$PROJ_DIR/.worktrees" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l | tr -d ' ')
if [ "$ACTIVE" -ge "$MAX_FEATURES" ]; then
	echo "FATAL: $ACTIVE/$MAX_FEATURES feature worktrees active — throttled." >&2
	echo "       Complete or remove an existing feature first." >&2
	echo "       Active worktrees:" >&2
	ls -d "$PROJ_DIR/.worktrees"/*/ 2>/dev/null | sed 's|.*/||; s|/$||; s|^|         |' >&2
	exit 1
fi
did "concurrency OK ($ACTIVE/$MAX_FEATURES active)"

# --- git worktree -----------------------------------------------------------
step "2/4  Git worktree"
if [ -d "$WORKTREE_DIR" ]; then
	skip "worktree already exists at $WORKTREE_DIR"
else
	mkdir -p "$PROJ_DIR/.worktrees"
	( cd "$PROJ_DIR" && git worktree add "$WORKTREE_DIR" -b "$BRANCH" )
	did "created worktree at $WORKTREE_DIR on branch $BRANCH"
fi

# --- hermes profile ---------------------------------------------------------
step "3/4  Hermes profile $PROFILE"
if [ -d "$HOME/.hermes/profiles/$PROFILE" ]; then
	skip "profile $PROFILE exists — reconfiguring"
else
	hermes profile create "$PROFILE"; did "created $PROFILE"
fi
hermes -p "$PROFILE" config set model.default  "$PROJECT_MODEL"
hermes -p "$PROFILE" config set model.provider custom
hermes -p "$PROFILE" config set model.base_url "$KEIROUTER_BASE_URL"

# Workspace: feature agents are scoped to their worktree + vault.
# They may NOT modify the main project directory (shared layers are read-only).
hermes -p "$PROFILE" config set workspace.root "$WORKTREE_DIR"
hermes -p "$PROFILE" config set workspace.allow "[$VAULT_DIR]"
hermes -p "$PROFILE" config set workspace.deny  "[$HOME/ghiath,$IPPANG_ROOT/_instance,$ENG_VAULT,$PROJ_DIR]"
did "workspace: rw $WORKTREE_DIR + $VAULT_DIR; main project read-only"

# Seed skills based on project platform
NOTE="$VAULT_DIR/00-context.md"
PLATFORM=""
if [ -f "$NOTE" ]; then
	PLATFORM="$(awk '/^platform:/{print $2}' "$NOTE")"
fi

seed_skill "$PROFILE" scaffold
seed_skill "$PROFILE" build-report
seed_skill "$PROFILE" teardown

case "$PLATFORM" in
	android|kmp|mobile) seed_skill "$PROFILE" android-dev ;;
	web|astro|react)    seed_skill "$PROFILE" web-dev ;;
	backend)            seed_skill "$PROFILE" backend-dev ;;
esac

write_soul "$PROFILE" "$ROOT/souls/project.md" "$NAME"
did "skills and soul configured"

# --- summary ----------------------------------------------------------------
step "4/4  Summary"
echo
echo "  Feature '$FEATURE' is ready for project '$NAME'."
echo "  Worktree:  $WORKTREE_DIR"
echo "  Branch:    $BRANCH"
echo "  Profile:   $PROFILE"
echo "  Agent:     hermes -p $PROFILE -z \"<prompt>\""
echo
echo "  To remove this feature worktree:"
echo "    cd $PROJ_DIR && git worktree remove .worktrees/$FEATURE"
echo "    hermes profile delete $PROFILE --yes"
