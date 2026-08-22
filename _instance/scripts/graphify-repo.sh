#!/usr/bin/env bash
#
# graphify-repo.sh - Run Graphify AST knowledge graph analysis on a codebase directory
#
#   ./scripts/graphify-repo.sh <target_dir>
#

set -euo pipefail

RAW_TARGET="${1:-}"
if [ -n "$RAW_TARGET" ] && [ -d "$RAW_TARGET" ]; then
	TARGET_DIR="$(cd "$RAW_TARGET" && pwd)"
else
	TARGET_DIR=""
fi

cd "$(dirname "$0")/.."
ROOT="$(pwd)"

set -a
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"
set +a

if [ -z "$TARGET_DIR" ]; then
	TARGET_DIR="${PROJECTS_DIR:-$IPPANG_ROOT/projects}"
fi

if [ ! -d "$TARGET_DIR" ]; then
	echo "Error: Target directory '$TARGET_DIR' does not exist." >&2
	exit 1
fi

echo "==> Running Graphify AST Analysis on $TARGET_DIR"

if command -v graphify >/dev/null 2>&1; then
	graphify "$TARGET_DIR"
elif command -v npx >/dev/null 2>&1; then
	npx -y @sentropic/graphify "$TARGET_DIR" || npx -y graphify "$TARGET_DIR"
else
	echo "Warning: graphify CLI or npx not found on PATH." >&2
	exit 1
fi

echo "==> Graphify analysis complete for $TARGET_DIR"
