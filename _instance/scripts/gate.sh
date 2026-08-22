#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"

PROJ_DIR="${1:?usage: gate.sh <project-dir> <security|infra>}"
TYPE="${2:?usage: gate.sh <project-dir> <security|infra>}"

[ -d "$PROJ_DIR" ] || { echo "FATAL: no project dir $PROJ_DIR" >&2; exit 1; }

cd "$PROJ_DIR"

if [[ "$TYPE" == "security" ]]; then
    # Tier 1
    echo "Running Tier 1 Security Gate..."
    FAIL=0
    
    if grep -rnE 'AKIA[A-Z0-9]{16}|Bearer |password\s*=\s*"[^"]+"|-----BEGIN.*PRIVATE KEY-----' . --exclude-dir=.git > .sec_findings 2>/dev/null; then
        echo "FAIL: Found secret patterns" >&2
        cat .sec_findings >&2
        FAIL=1
    fi
    rm -f .sec_findings

    if [ -f "androidApp/src/main/AndroidManifest.xml" ]; then
        if grep -qE 'READ_CONTACTS|ACCESS_FINE_LOCATION|READ_EXTERNAL_STORAGE|CAMERA|RECORD_AUDIO' "androidApp/src/main/AndroidManifest.xml"; then
            echo "FAIL: Found dangerous permissions in AndroidManifest.xml" >&2
            FAIL=1
        fi
    fi
    
    if [ $FAIL -eq 1 ]; then
        exit 1
    fi

    # Tier 2
    echo "Tier 2: LLM security review would run here"

elif [[ "$TYPE" == "infra" ]]; then
    # Tier 1
    echo "Running Tier 1 Infra Gate..."
    
    if [ -f "gradlew" ]; then
        if ! ./gradlew assembleDebug >/dev/null; then
            echo "FAIL: gradlew assembleDebug failed" >&2
            exit 1
        fi
    fi
    
    if [ -f "package.json" ]; then
        if ! npm run build >/dev/null; then
            echo "FAIL: npm run build failed" >&2
            exit 1
        fi
    fi
    
    # Tier 2
    echo "Tier 2: LLM infra review would run here"

else
    echo "Unknown gate type: $TYPE" >&2
    exit 1
fi
