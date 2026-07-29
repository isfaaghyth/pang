#!/usr/bin/env bash
#
# install-android-sdk.sh - install the Android command-line toolchain ONCE into
# a shared location every engineering project reuses. Idempotent: re-running
# only fills in what is missing.
#
#   ./scripts/install-android-sdk.sh
#
# WHERE: ~/ippang/_shared/android-sdk. Shared, not per-project - the SDK is ~4GB
# and identical for every app, so duplicating it per project would waste disk
# and download time. It lives under _shared/ precisely because agents.conf
# reserves that directory for tooling referenced by every project.
#
# WHAT it is NOT: no emulator, no system images. This is a headless VPS with no
# GPU; an emulator would be unusable and huge. Builds, unit tests, lint, APK/AAB
# assembly and `adb` (to a networked device) are what work here. Instrumented
# tests that need a device run against a physical phone over `adb connect`, or
# on a real CI runner - not on this box.
#
# It touches NOTHING of the personal instance: everything lands under
# ~/ippang/_shared and (for the JDK) via apt, which is system-wide but additive.

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck disable=SC1091
source "$ROOT/agents.conf" 2>/dev/null || source "$ROOT/agents.conf.example"

SDK_ROOT="${ANDROID_SDK_ROOT:-$IPPANG_ROOT/_shared/android-sdk}"
# cmdline-tools build. Google ships no "latest" symlink; this is a pinned build
# and can be bumped when a newer one is published. Override with CLI_TOOLS_VER.
CLI_TOOLS_VER="${CLI_TOOLS_VER:-11076708}"
# Target API + build tools. compileSdk 35 = Android 15. Override per your app.
ANDROID_PLATFORM="${ANDROID_PLATFORM:-android-35}"
BUILD_TOOLS="${BUILD_TOOLS:-35.0.0}"
# AGP 8.x requires JDK 17. 17 is the safe, universally-supported default.
JDK_VERSION="${JDK_VERSION:-17}"

step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }
did()  { printf '    \033[32mdone\033[0m  %s\n' "$1"; }
skip() { printf '    \033[33mskip\033[0m  %s\n' "$1"; }

# ---------------------------------------------------------------------------
step "1/5  JDK $JDK_VERSION"
# ---------------------------------------------------------------------------
if command -v javac >/dev/null 2>&1 && javac -version 2>&1 | grep -qE "\b(${JDK_VERSION}|1[7-9]|2[0-9])\b"; then
	skip "JDK present: $(javac -version 2>&1)"
	JAVA_HOME_DETECTED="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
else
	echo "    installing openjdk-${JDK_VERSION}-jdk-headless via apt (needs sudo)"
	sudo apt-get update -qq
	sudo apt-get install -y -qq "openjdk-${JDK_VERSION}-jdk-headless" unzip
	JAVA_HOME_DETECTED="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
	did "JDK installed: $(javac -version 2>&1)"
fi

# ---------------------------------------------------------------------------
step "2/5  cmdline-tools"
# ---------------------------------------------------------------------------
# The canonical layout the sdkmanager expects is
#   $SDK_ROOT/cmdline-tools/latest/bin/sdkmanager
SDKM="$SDK_ROOT/cmdline-tools/latest/bin/sdkmanager"
if [ -x "$SDKM" ]; then
	skip "cmdline-tools already at $SDK_ROOT/cmdline-tools/latest"
else
	mkdir -p "$SDK_ROOT/cmdline-tools"
	TMP="$(mktemp -d)"
	URL="https://dl.google.com/android/repository/commandlinetools-linux-${CLI_TOOLS_VER}_latest.zip"
	echo "    downloading $URL"
	curl -fsSL "$URL" -o "$TMP/clt.zip"
	unzip -q "$TMP/clt.zip" -d "$TMP"
	# The zip extracts to cmdline-tools/ ; move it under the required 'latest/'.
	rm -rf "$SDK_ROOT/cmdline-tools/latest"
	mv "$TMP/cmdline-tools" "$SDK_ROOT/cmdline-tools/latest"
	rm -rf "$TMP"
	did "cmdline-tools installed"
fi

export ANDROID_SDK_ROOT="$SDK_ROOT" ANDROID_HOME="$SDK_ROOT"
export JAVA_HOME="${JAVA_HOME:-$JAVA_HOME_DETECTED}"
export PATH="$SDK_ROOT/cmdline-tools/latest/bin:$SDK_ROOT/platform-tools:$PATH"

# ---------------------------------------------------------------------------
step "3/5  Accept licenses"
# ---------------------------------------------------------------------------
# Idempotent: writing the license hashes again is harmless. yes-piped so it is
# non-interactive.
yes 2>/dev/null | "$SDKM" --licenses --sdk_root="$SDK_ROOT" >/dev/null 2>&1 || true
did "licenses accepted"

# ---------------------------------------------------------------------------
step "4/5  Platform, build-tools, platform-tools"
# ---------------------------------------------------------------------------
# sdkmanager is idempotent - a package already installed is a no-op.
"$SDKM" --sdk_root="$SDK_ROOT" \
	"platform-tools" \
	"platforms;$ANDROID_PLATFORM" \
	"build-tools;$BUILD_TOOLS" >/dev/null
did "installed platform-tools, platforms;$ANDROID_PLATFORM, build-tools;$BUILD_TOOLS"

# ---------------------------------------------------------------------------
step "5/5  Shared env file"
# ---------------------------------------------------------------------------
# One file the skill (and any agent shell) sources to get the toolchain on PATH.
# Written under _shared so every project references the same one.
ENV_FILE="$IPPANG_ROOT/_shared/android-env.sh"
cat > "$ENV_FILE" <<EOF
# Generated by install-android-sdk.sh - source this before any Android CLI work.
export ANDROID_SDK_ROOT="$SDK_ROOT"
export ANDROID_HOME="$SDK_ROOT"
export JAVA_HOME="$JAVA_HOME"
export PATH="\$ANDROID_SDK_ROOT/cmdline-tools/latest/bin:\$ANDROID_SDK_ROOT/platform-tools:\$ANDROID_SDK_ROOT/build-tools/$BUILD_TOOLS:\$JAVA_HOME/bin:\$PATH"
EOF
did "wrote $ENV_FILE"

echo
echo "Android CLI ready. Verify:"
echo "  source $ENV_FILE && adb --version && sdkmanager --list_installed"
echo
echo "Projects get sdk.dir automatically: new-project.sh writes local.properties"
echo "for android/kmp platforms, so ./gradlew works without any env at all."
