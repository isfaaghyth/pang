#!/usr/bin/env bash
#
# build-report.sh <project> [variant] - build, test, and report to Telegram.
#
#   ./scripts/build-report.sh todoapp
#   ./scripts/build-report.sh todoapp release
#
# This is the ONE command the orchestrator runs after making a change. It:
#   1. assembles the APK
#   2. runs JVM unit tests AND Compose preview screenshot tests (one Gradle
#      task - roborazzi's generated preview tests live in the unit test source
#      set, so testDebugUnitTest covers both and writes one JUnit XML)
#   3. sends a plain-text summary, the APK, and a screenshot album to Telegram
#   4. appends a real entry to the project's vault 40-reports.md
#
# Exits non-zero if the build or any test failed, so the agent cannot report a
# success it did not get.
#
# Screenshot tests render through Robolectric on the JVM. No device, no
# emulator - which is the only reason visual regression testing is possible on
# this headless box at all.

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck disable=SC1091
# shellcheck source=lib-config.sh
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"

NAME="${1:?usage: build-report.sh <project> [variant]}"
VARIANT="${2:-debug}"
PROJ_DIR="$IPPANG_ROOT/$NAME"
DELIVER="$ROOT/scripts/deliver.sh"

[ -d "$PROJ_DIR" ] || { echo "FATAL: no project dir $PROJ_DIR" >&2; exit 1; }
[ -x "$PROJ_DIR/gradlew" ] || { echo "FATAL: no ./gradlew in $PROJ_DIR - scaffold it first" >&2; exit 1; }

step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }

# Capitalised variant for Gradle task names: debug -> Debug.
VC="$(printf '%s' "${VARIANT:0:1}" | tr '[:lower:]' '[:upper:]')${VARIANT:1}"

# shellcheck disable=SC1091
[ -f "$IPPANG_ROOT/_shared/android-env.sh" ] && source "$IPPANG_ROOT/_shared/android-env.sh"

# --- project shape ---------------------------------------------------------
# Android-only projects are a single app/ module. KMP projects are shared/ (the
# multiplatform library holding all the UI) plus androidApp/ (a thin launcher),
# because since AGP 9 com.android.application and the KMP plugin cannot be
# applied to the same module. The task names differ accordingly.
if [ -d "$PROJ_DIR/shared" ] && [ -d "$PROJ_DIR/androidApp" ]; then
	SHAPE="kmp"
	APK_DIR="$PROJ_DIR/androidApp/build/outputs/apk/$VARIANT"
	TEST_MOD_DIR="$PROJ_DIR/shared"
	# testAndroidHostTest is the only task that RUNS commonTest here: the ios
	# targets need macOS and the wasmJs ones need a browser.
	TASKS=(":androidApp:assemble$VC" ":shared:testAndroidHostTest")
	TEST_TASK="testAndroidHostTest"
elif [ -d "$PROJ_DIR/app" ]; then
	SHAPE="android"
	APK_DIR="$PROJ_DIR/app/build/outputs/apk/$VARIANT"
	TEST_MOD_DIR="$PROJ_DIR/app"
	TASKS=("assemble$VC" "test${VC}UnitTest")
	TEST_TASK="test${VC}UnitTest"
else
	echo "FATAL: no app/ (android) or shared/+androidApp/ (kmp) in $PROJ_DIR" >&2; exit 1
fi
MOD_DIR="$TEST_MOD_DIR"

HAS_ROBORAZZI=0
grep -q 'roborazzi' "$MOD_DIR/build.gradle.kts" 2>/dev/null && HAS_ROBORAZZI=1

# --- screenshot baselines --------------------------------------------------
# verify* compares against committed reference PNGs. On a project that has
# never recorded them there is nothing to compare to, and the task fails in a
# way that reads like a regression. Record once, silently, the first time.
if [ "$HAS_ROBORAZZI" = 1 ] && [ -z "$(ls -A "$MOD_DIR/src/test/screenshots" 2>/dev/null)" ]; then
	step "Recording screenshot baselines (first run)"
	( cd "$PROJ_DIR" && ./gradlew "recordRoborazzi$VC" --no-configuration-cache -q ) \
		|| echo "    baseline recording failed - continuing; screenshots will be reported as failures"
fi

# --- build + test ----------------------------------------------------------
step "Building $NAME ($VARIANT)"
[ "$HAS_ROBORAZZI" = 1 ] && TASKS+=("verifyRoborazzi$VC")

LOG="$(mktemp)"
BUILD_RC=0
# --continue so a unit-test failure still lets the screenshot comparison run;
# a report that covers only the first failure is not worth sending.
( cd "$PROJ_DIR" && ./gradlew "${TASKS[@]}" --continue --no-configuration-cache ) >"$LOG" 2>&1 || BUILD_RC=$?
tail -5 "$LOG"

# --- parse results ---------------------------------------------------------
# JUnit XML is the machine-readable record; the console log is not.
RESULTS_DIR="$MOD_DIR/build/test-results/$TEST_TASK"
read -r TESTS FAILURES SKIPPED < <(python3 - "$RESULTS_DIR" <<'PY'
import sys, glob, os
import xml.etree.ElementTree as ET
tests = failures = skipped = 0
for f in glob.glob(os.path.join(sys.argv[1], "TEST-*.xml")):
    try:
        r = ET.parse(f).getroot()
    except ET.ParseError:
        continue
    tests    += int(r.get("tests", 0))
    failures += int(r.get("failures", 0)) + int(r.get("errors", 0))
    skipped  += int(r.get("skipped", 0))
print(tests, failures, skipped)
PY
)
PASSED=$((TESTS - FAILURES - SKIPPED))

# Roborazzi writes <name>_compare.png (a labelled Reference | Diff | New strip)
# and <name>_actual.png next to each other on a mismatch.
SHOT_DIR="$MOD_DIR/build/outputs/roborazzi"
DIFFS=()
while IFS= read -r f; do [ -n "$f" ] && DIFFS+=("$f"); done < <(ls "$SHOT_DIR"/*_compare.png 2>/dev/null || true)
REFS=()
while IFS= read -r f; do [ -n "$f" ] && REFS+=("$f"); done < <(ls "$MOD_DIR/src/test/screenshots"/*.png 2>/dev/null || true)

APK="$(ls "$APK_DIR/"*.apk 2>/dev/null | head -1 || true)"
APK_SIZE=""
[ -n "$APK" ] && APK_SIZE="$(du -h "$APK" | cut -f1 | tr -d ' ')"

# --- summary ---------------------------------------------------------------
if [ "$BUILD_RC" -eq 0 ]; then STATUS="BUILD SUCCESSFUL"; else STATUS="BUILD FAILED"; fi
SUMMARY="$NAME — $STATUS"
if [ "$TESTS" -gt 0 ]; then
	SUMMARY="$SUMMARY
tests: $PASSED/$TESTS passed"
	[ "$FAILURES" -gt 0 ] && SUMMARY="$SUMMARY ($FAILURES failed)"
	[ "$SKIPPED" -gt 0 ]  && SUMMARY="$SUMMARY ($SKIPPED skipped)"
fi
if [ "$HAS_ROBORAZZI" = 1 ]; then
	if [ "${#DIFFS[@]}" -gt 0 ]; then
		SUMMARY="$SUMMARY
screenshots: ${#DIFFS[@]} changed"
	else
		SUMMARY="$SUMMARY
screenshots: ${#REFS[@]} unchanged"
	fi
elif [ "$SHAPE" = "kmp" ]; then
	SUMMARY="$SUMMARY
screenshots: n/a (KMP - preview tests are Android-target only)"
fi
[ -n "$APK" ] && SUMMARY="$SUMMARY
apk: $APK_SIZE"

# On failure, say WHY. Gradle puts the real cause under "* What went wrong:";
# a Kotlin compile error appears earlier as an "e: " line. Prefer the compile
# error (more specific), else the first two lines of the what-went-wrong block.
if [ "$BUILD_RC" -ne 0 ]; then
	ERR="$(grep -m1 '^e: ' "$LOG" | cut -c1-300 || true)"
	[ -n "$ERR" ] || ERR="$(awk '/^\* What went wrong:/{f=1;next} f&&NF{print;n++} n>=2{exit}' "$LOG" | cut -c1-300 || true)"
	[ -n "$ERR" ] && SUMMARY="$SUMMARY

$ERR"
	SUMMARY="$SUMMARY
log: $LOG"
fi

step "Reporting to Telegram"
echo "$SUMMARY"
"$DELIVER" --text "$SUMMARY" || echo "    (summary not delivered)"

# --- artifacts -------------------------------------------------------------
# APK first: it is the thing Isfa installs. 50MB is Telegram's bot ceiling.
if [ -n "$APK" ]; then
	if [ "$(stat -f%z "$APK" 2>/dev/null || stat -c%s "$APK")" -gt 52428800 ]; then
		"$DELIVER" --text "apk is >50MB, too big for Telegram: $APK" || true
	else
		"$DELIVER" "$APK" "$NAME $VARIANT build" || echo "    (apk not delivered)"
	fi
fi

# Diffs when something changed, references otherwise - a gallery of what the
# app currently looks like is useful even on a clean run.
if [ "${#DIFFS[@]}" -gt 0 ]; then
	CAP="$NAME: ${#DIFFS[@]} screenshot(s) changed (reference | diff | new)"
	[ "${#DIFFS[@]}" -gt 10 ] && CAP="$CAP — showing first 10"
	"$DELIVER" --album "$CAP" "${DIFFS[@]}" || echo "    (diffs not delivered)"
elif [ "${#REFS[@]}" -gt 0 ]; then
	CAP="$NAME: ${#REFS[@]} screenshot(s)"
	[ "${#REFS[@]}" -gt 10 ] && CAP="$CAP — showing first 10"
	"$DELIVER" --album "$CAP" "${REFS[@]}" || echo "    (screenshots not delivered)"
fi

# --- vault report ----------------------------------------------------------
# 40-reports.md previously existed as an unfilled template in every project.
NOTE="$ENG_VAULT/$NAME/40-reports.md"
if [ -f "$NOTE" ]; then
	{
		echo
		echo "## $(date -u +%Y-%m-%dT%H:%M:%SZ) — $VARIANT"
		echo
		echo "- Result: $STATUS"
		echo "- Tasks: ${TASKS[*]}"
		[ -n "$APK" ] && echo "- APK: \`${APK#"$IPPANG_ROOT/"}\` ($APK_SIZE)"
		[ "$TESTS" -gt 0 ] && echo "- Tests: $PASSED/$TESTS passed, $FAILURES failed, $SKIPPED skipped"
		if [ "$HAS_ROBORAZZI" = 1 ]; then
			echo "- Screenshots: ${#REFS[@]} baselines, ${#DIFFS[@]} changed"
		fi
		[ "$BUILD_RC" -ne 0 ] && echo "- Log: \`$LOG\` (on disk; not synced to the vault)"
	} >> "$NOTE"
	echo "    appended to $NOTE"
fi

exit "$BUILD_RC"
