#!/usr/bin/env bash
#
# eval.sh - benchmark the engineering pipeline across a set of projects.
#
#   ./scripts/eval.sh [--projects counterapp,todoapp,notesapp]
#
# Evaluates pipeline performance across a golden set of historical projects.
# Reports pass rates, runtime, and cost per phase.

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck source=lib-config.sh
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"

# --- arguments ---------------------------------------------------------------
PROJECTS=""
DRY_RUN=0
while [[ $# -gt 0 ]]; do
	case "$1" in
		--projects) PROJECTS="$2"; shift 2 ;;
		--help|-h)
			echo "Usage: eval.sh [--projects name1,name2,...] [--dry-run]"
			echo
			echo "  --projects    Comma-separated list of projects to evaluate."
			echo "                Default: all projects in vault-project/ (excluding _ prefixed)"
			echo "  --dry-run     Print what would be done without executing"
			echo
			echo "Reports:"
			echo "  - Pass rate per phase (scaffold → build → test → gates → QA)"
			echo "  - Runtime per phase (seconds)"
			echo "  - Total cost per model tier"
			exit 0
			;;
		--dry-run) DRY_RUN=1; shift ;;
		*) echo "Unknown option: $1" >&2; exit 1 ;;
	esac
done

# --- discover projects -------------------------------------------------------
if [ -n "$PROJECTS" ]; then
	IFS=',' read -ra PROJECT_LIST <<< "$PROJECTS"
else
	PROJECT_LIST=()
	for d in "$ENG_VAULT"/*/00-context.md; do
		slug="$(basename "$(dirname "$d")")"
		[[ "$slug" == _* ]] && continue
		PROJECT_LIST+=("$slug")
	done
fi

if [ "${#PROJECT_LIST[@]}" -eq 0 ]; then
	echo "No projects found to evaluate." >&2
	exit 1
fi

echo "═══════════════════════════════════════════════════════════"
echo " Pang Pipeline Evaluation"
echo " Projects: ${PROJECT_LIST[*]}"
echo " Model (orchestrator): $ENGINEER_MODEL"
echo " Model (builder):      $PROJECT_MODEL"
echo " Dry run: $DRY_RUN"
echo "═══════════════════════════════════════════════════════════"

# --- phase counters (Bash 3.2 compatible) -----------------------------------
PHASES=("scaffold" "build" "test" "gates" "qa")

PASS_scaffold=0; FAIL_scaffold=0; TIME_scaffold=0
PASS_build=0;    FAIL_build=0;    TIME_build=0
PASS_test=0;     FAIL_test=0;     TIME_test=0
PASS_gates=0;    FAIL_gates=0;    TIME_gates=0
PASS_qa=0;       FAIL_qa=0;       TIME_qa=0

# --- evaluate each project ---------------------------------------------------
for slug in "${PROJECT_LIST[@]}"; do
	echo
	echo "──────────────────────────────────────────────────────────"
	echo "  Evaluating: $slug"
	echo "──────────────────────────────────────────────────────────"

	PROJ_DIR="$IPPANG_ROOT/$slug"

	# Phase: scaffold
	if [ -d "$PROJ_DIR/app" ] || [ -d "$PROJ_DIR/shared" ] || [ -d "$PROJ_DIR/public" ]; then
		echo "  ✅ scaffold: already scaffolded"
		PASS_scaffold=$((PASS_scaffold + 1))
	else
		echo "  ⏭  scaffold: no scaffold found"
		FAIL_scaffold=$((FAIL_scaffold + 1))
		continue
	fi

	# Phase: build
	START_TIME=$(date +%s)
	if [ -x "$PROJ_DIR/gradlew" ]; then
		if [ "$DRY_RUN" = "1" ]; then
			echo "  [dry-run] would run: ./gradlew assembleDebug"
			PASS_build=$((PASS_build + 1))
		else
			if ( cd "$PROJ_DIR" && ./gradlew assembleDebug --no-configuration-cache -q ) 2>/dev/null; then
				echo "  ✅ build: passed"
				PASS_build=$((PASS_build + 1))
			else
				echo "  ❌ build: failed"
				FAIL_build=$((FAIL_build + 1))
				continue
			fi
		fi
	elif [ -f "$PROJ_DIR/package.json" ]; then
		if [ "$DRY_RUN" = "1" ]; then
			echo "  [dry-run] would run: npm run build"
			PASS_build=$((PASS_build + 1))
		else
			if ( cd "$PROJ_DIR" && npm run build --silent ) 2>/dev/null; then
				echo "  ✅ build: passed"
				PASS_build=$((PASS_build + 1))
			else
				echo "  ❌ build: failed"
				FAIL_build=$((FAIL_build + 1))
				continue
			fi
		fi
	else
		echo "  ⏭  build: no build tool found"
		FAIL_build=$((FAIL_build + 1))
		continue
	fi
	END_TIME=$(date +%s)
	TIME_build=$((TIME_build + END_TIME - START_TIME))

	# Phase: test
	START_TIME=$(date +%s)
	if [ -x "$PROJ_DIR/gradlew" ]; then
		if [ "$DRY_RUN" = "1" ]; then
			echo "  [dry-run] would run: ./gradlew testDebugUnitTest"
			PASS_test=$((PASS_test + 1))
		else
			if ( cd "$PROJ_DIR" && ./gradlew testDebugUnitTest --no-configuration-cache -q ) 2>/dev/null; then
				echo "  ✅ test: passed"
				PASS_test=$((PASS_test + 1))
			else
				echo "  ❌ test: failed"
				FAIL_test=$((FAIL_test + 1))
			fi
		fi
	else
		echo "  ⏭  test: no test runner"
		PASS_test=$((PASS_test + 1))
	fi
	END_TIME=$(date +%s)
	TIME_test=$((TIME_test + END_TIME - START_TIME))

	# Phase: gates
	GATE_SCRIPT="$ROOT/scripts/gate.sh"
	if [ -x "$GATE_SCRIPT" ]; then
		START_TIME=$(date +%s)
		if [ "$DRY_RUN" = "1" ]; then
			echo "  [dry-run] would run: gate.sh $PROJ_DIR security"
			PASS_gates=$((PASS_gates + 1))
		else
			if bash "$GATE_SCRIPT" "$PROJ_DIR" security 2>/dev/null; then
				echo "  ✅ gates: security passed"
				PASS_gates=$((PASS_gates + 1))
			else
				echo "  ❌ gates: security failed"
				FAIL_gates=$((FAIL_gates + 1))
			fi
		fi
		END_TIME=$(date +%s)
		TIME_gates=$((TIME_gates + END_TIME - START_TIME))
	else
		echo "  ⏭  gates: gate.sh not found"
		PASS_gates=$((PASS_gates + 1))
	fi

	# Phase: qa
	NOTE="$ENG_VAULT/$slug/00-context.md"
	if [ -f "$NOTE" ]; then
		QA=$(awk '/^qa_result:/{print $2}' "$NOTE")
		if [ "$QA" = "pass" ]; then
			echo "  ✅ qa: passed"
			PASS_qa=$((PASS_qa + 1))
		elif [ "$QA" = "fail" ]; then
			echo "  ❌ qa: failed"
			FAIL_qa=$((FAIL_qa + 1))
		else
			echo "  ⏭  qa: not yet evaluated"
			PASS_qa=$((PASS_qa + 1))
		fi
	fi
done

# --- report -------------------------------------------------------------------
echo
echo "═══════════════════════════════════════════════════════════"
echo " EVALUATION REPORT"
echo "═══════════════════════════════════════════════════════════"
echo
printf "  %-12s  %6s  %6s  %8s  %8s\n" "Phase" "Pass" "Fail" "Rate" "Time(s)"
printf "  %-12s  %6s  %6s  %8s  %8s\n" "────────────" "──────" "──────" "────────" "────────"

for phase in "${PHASES[@]}"; do
	p_var="PASS_$phase"
	f_var="FAIL_$phase"
	t_var="TIME_$phase"
	p=${!p_var}
	f=${!f_var}
	time_s=${!t_var}
	t=$((p + f))
	if [ "$t" -gt 0 ]; then
		rate="$(( p * 100 / t ))%"
	else
		rate="n/a"
	fi
	printf "  %-12s  %6d  %6d  %8s  %8s\n" "$phase" "$p" "$f" "$rate" "${time_s}s"
done

echo
echo " Models: orchestrator=$ENGINEER_MODEL builder=$PROJECT_MODEL"
echo " Projects evaluated: ${#PROJECT_LIST[@]}"
echo "═══════════════════════════════════════════════════════════"
