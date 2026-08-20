#!/usr/bin/env bash
#
# fetch-skill-repo.sh - Fast on-demand skill fetching via skills CLI (npx -y skills add <repo>)
# for remote skill repositories declared in agents.yaml.
#
#   ./scripts/fetch-skill-repo.sh <profile> <platform>
#

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

# shellcheck source=scripts/lib-config.sh
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"

PROFILE="${1:?usage: fetch-skill-repo.sh <profile> <platform>}"
PLATFORM="${2:?usage: fetch-skill-repo.sh <profile> <platform>}"

YAML_FILE="$ROOT/agents.yaml"
[ -f "$YAML_FILE" ] || exit 0

did()  { printf '    \033[32mdone\033[0m  %s\n' "$1"; }
step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }

# Zero-dependency Python parser for agents.yaml platform_skills.<platform>.repos
REPOS=$(python3 - "$YAML_FILE" "$PLATFORM" <<'PY'
import sys

yaml_path = sys.argv[1]
target_platform = sys.argv[2]

in_platform_skills = False
current_platform = None
in_repos = False

try:
    with open(yaml_path, "r", encoding="utf-8") as f:
        for line in f:
            line_raw = line
            line = line.rstrip()
            if not line or line.lstrip().startswith("#"):
                continue
            
            indent = len(line) - len(line.lstrip())
            
            if indent == 0 and line.startswith("platform_skills:"):
                in_platform_skills = True
                continue
                
            if in_platform_skills and indent == 0:
                in_platform_skills = False
                
            if in_platform_skills:
                if indent == 2 and line.strip().endswith(":"):
                    current_platform = line.strip()[:-1]
                    in_repos = False
                elif indent == 4 and current_platform == target_platform and line.strip() == "repos:":
                    in_repos = True
                elif indent == 6 and current_platform == target_platform and in_repos and line.strip().startswith("- "):
                    repo = line.strip()[2:].strip()
                    print(repo)
except Exception:
    pass
PY
)

if [ -z "$REPOS" ]; then
    exit 0
fi

step "Adding remote skills via skills CLI for [$PLATFORM]"

PROFILE_DEST="$HOME/.hermes/profiles/$PROFILE/skills/custom"
mkdir -p "$PROFILE_DEST"

while read -r repo; do
    [ -n "$repo" ] || continue
    
    # Use npx -y skills add or skills add if available
    if command -v skills >/dev/null 2>&1; then
        ( cd "$PROFILE_DEST" && skills add "$repo" --yes 2>/dev/null || true )
        did "added remote skills from [$repo] via skills CLI"
    elif command -v npx >/dev/null 2>&1; then
        ( cd "$PROFILE_DEST" && npx -y skills add "$repo" --yes 2>/dev/null || true )
        did "added remote skills from [$repo] via npx skills"
    else
        # Fallback to sparse git clone if skills CLI unavailable
        owner="$(echo "$repo" | cut -d/ -f1)"
        target_dir="$ROOT/skills/$PLATFORM/$owner"
        mkdir -p "$(dirname "$target_dir")"
        if [ ! -d "$target_dir/.git" ]; then
            git clone -q --depth=1 "https://github.com/$repo.git" "$target_dir" 2>/dev/null || true
        fi
        did "added remote skills from [$repo] via fallback"
    fi
done <<< "$REPOS"
