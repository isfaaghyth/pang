#!/usr/bin/env bash
#
# seed-cron.sh - copy the ippang hermes cron tick scripts into ~/.hermes/scripts/.
#
# `hermes cron --script <name>` resolves names under ~/.hermes/scripts/, which is
# a single shared directory for ALL profiles on this host. ghiath's reminder-tick.py
# and vault-tick.py already live there; this only ADDS files and never removes or
# overwrites one it does not own.
#
#   ./scripts/seed-cron.sh
#
# Registering the job itself is a one-time step:
#   hermes cron create '* * * * *' --no-agent --script project-tick.py \
#       --deliver telegram --name ippang-projects
#
# Use a cron EXPRESSION, not a bare duration - '1m' means "once, a minute from
# now", which is the mistake commit b477999 fixed on the ghiath side.

set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/hermes-cron"
DEST="$HOME/.hermes/scripts"

[ -d "$SRC" ] || { echo "no scripts to seed at $SRC" >&2; exit 1; }
mkdir -p "$DEST"

copied=0
for f in "$SRC"/*.py; do
	[ -e "$f" ] || continue
	base="$(basename "$f")"
	# Refuse to clobber a ghiath-owned tick script if a name ever collides.
	case "$base" in
		reminder-tick.py|vault-tick.py)
			echo "  REFUSING to overwrite ghiath's $base" >&2; exit 1 ;;
	esac
	cp "$f" "$DEST/"
	echo "  seeded $base -> $DEST/"
	copied=$((copied + 1))
done

[ "$copied" -gt 0 ] || { echo "no *.py found in $SRC" >&2; exit 1; }
echo "done. $copied script(s) seeded."
echo "check the jobs:  hermes cron list"
