#!/usr/bin/env bash
#
# install-android-sdk.sh - install the Android toolchain ONCE into a shared
# location every engineering project reuses. Idempotent: re-running only fills
# in what is missing.
#
#   ./scripts/install-android-sdk.sh
#
# HOW: via Google's official Android CLI (`android`), not hand-driven
# sdkmanager. The CLI owns SDK package installation, licence acceptance and
# path discovery, which is three fewer things for this script to get wrong. It
# does NOT build - `./gradlew` is still the build tool - but it is the supported
# entry point for everything around the build.
#
#   https://developer.android.com/tools/agents/android-cli
#
# WHERE: whatever `android info` reports as the SDK root. On the VPS that is a
# fresh install; on a Mac with Android Studio it is the existing
# ~/Library/Android/sdk, which is correct - the SDK is ~4GB and identical for
# every app, so a second copy would only waste disk.
#
# WHAT it is NOT: no emulator, no system images. This is a headless VPS with no
# GPU; an emulator would be unusable and huge. Builds, unit tests, Compose
# preview screenshot tests (which render on the JVM, no device), lint and
# APK/AAB assembly are what work here. Instrumented tests that need a device run
# against a physical phone over `adb connect`, or on a real CI runner.
#
# It touches NOTHING of the personal instance.

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck disable=SC1091
# shellcheck source=lib-config.sh
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"

# Target API + build tools. Override per your app.
ANDROID_PLATFORM="${ANDROID_PLATFORM:-android-36}"
BUILD_TOOLS="${BUILD_TOOLS:-36.0.0}"
# AGP 9 requires JDK 17+. 17 is the safe, universally-supported floor.
JDK_VERSION="${JDK_VERSION:-17}"

# Android CLI phones home with command/flag usage by default. This is an
# unattended agent box, so opt out on every invocation.
ANDROID="android --no-metrics"

step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }
did()  { printf '    \033[32mdone\033[0m  %s\n' "$1"; }
skip() { printf '    \033[33mskip\033[0m  %s\n' "$1"; }

# ---------------------------------------------------------------------------
step "1/5  JDK $JDK_VERSION"
# ---------------------------------------------------------------------------
if command -v javac >/dev/null 2>&1 && javac -version 2>&1 | grep -qE "\b(${JDK_VERSION}|1[7-9]|2[0-9])\b"; then
	skip "JDK present: $(javac -version 2>&1)"
else
	case "$(uname -s)" in
		Linux)
			echo "    installing openjdk-${JDK_VERSION}-jdk-headless via apt (needs sudo)"
			sudo apt-get update -qq
			sudo apt-get install -y -qq "openjdk-${JDK_VERSION}-jdk-headless" unzip
			;;
		Darwin)
			command -v brew >/dev/null 2>&1 || { echo "FATAL: install Homebrew, or a JDK $JDK_VERSION, first" >&2; exit 1; }
			brew install --cask temurin@${JDK_VERSION}
			;;
		*) echo "FATAL: unsupported platform $(uname -s)" >&2; exit 1 ;;
	esac
	did "JDK installed: $(javac -version 2>&1)"
fi
# Resolve JAVA_HOME without readlink -f (absent on macOS).
if [ -n "${JAVA_HOME:-}" ]; then
	:
elif command -v /usr/libexec/java_home >/dev/null 2>&1; then
	JAVA_HOME="$(/usr/libexec/java_home)"
else
	JAVA_HOME="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
fi
export JAVA_HOME

# ---------------------------------------------------------------------------
step "2/5  Android CLI"
# ---------------------------------------------------------------------------
# The cask/package is published by Google (github.com/android/homebrew-tap,
# dl.google.com for apt). Homebrew requires the tap to be trusted explicitly.
if command -v android >/dev/null 2>&1; then
	skip "android CLI present: $($ANDROID --version 2>/dev/null | tail -1)"
	$ANDROID update >/dev/null 2>&1 || true
else
	case "$(uname -s)" in
		Darwin)
			brew tap android/tap
			brew trust --cask android/tap/android-cli
			brew install --cask android/tap/android-cli
			;;
		Linux)
			curl -fsSL https://dl.google.com/linux/linux_signing_key.pub \
				| sudo tee /etc/apt/keyrings/google.asc >/dev/null
			sudo sh -c 'echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/google.asc] http://dl.google.com/android/cli/latest/debian/ stable main" > /etc/apt/sources.list.d/android-cli.list'
			sudo apt-get update -qq
			sudo apt-get install -y -qq android-cli
			;;
	esac
	did "android CLI installed: $($ANDROID --version 2>/dev/null | tail -1)"
fi

# Sets up the agent environment (config dirs, default skills). Idempotent.
$ANDROID init >/dev/null 2>&1 || true
did "android init"

# ---------------------------------------------------------------------------
step "3/5  SDK packages"
# ---------------------------------------------------------------------------
# `android sdk install` accepts licences and is a no-op for anything already
# present, so this is safe to re-run.
$ANDROID sdk install \
	"platform-tools" \
	"platforms/$ANDROID_PLATFORM" \
	"build-tools/$BUILD_TOOLS"
did "installed platform-tools, platforms/$ANDROID_PLATFORM, build-tools/$BUILD_TOOLS"

# ---------------------------------------------------------------------------
step "4/5  Locate the SDK"
# ---------------------------------------------------------------------------
# Ask the CLI rather than guessing: on a Mac with Android Studio this is
# ~/Library/Android/sdk, on the VPS it is the CLI's own root.
SDK_ROOT="$($ANDROID info 2>/dev/null | awk -F': *' '/^sdk:/ {print $2; exit}')"
[ -n "$SDK_ROOT" ] && [ -d "$SDK_ROOT" ] || {
	echo "FATAL: 'android info' did not report a usable sdk path (got: '$SDK_ROOT')" >&2
	exit 1
}
did "sdk root: $SDK_ROOT"

# ---------------------------------------------------------------------------
step "5/5  Shared env file"
# ---------------------------------------------------------------------------
# One file the skill (and any agent shell) sources to get the toolchain on PATH.
# Written under _shared so every project references the same one.
mkdir -p "$IPPANG_ROOT/_shared"
ENV_FILE="$IPPANG_ROOT/_shared/android-env.sh"
cat > "$ENV_FILE" <<EOF
# Generated by install-android-sdk.sh - source this before any Android CLI work.
export ANDROID_SDK_ROOT="$SDK_ROOT"
export ANDROID_HOME="$SDK_ROOT"
export JAVA_HOME="$JAVA_HOME"
export PATH="\$ANDROID_SDK_ROOT/platform-tools:\$ANDROID_SDK_ROOT/build-tools/$BUILD_TOOLS:\$ANDROID_SDK_ROOT/cmdline-tools/latest/bin:\$JAVA_HOME/bin:\$PATH"
EOF
did "wrote $ENV_FILE"

echo
echo "Android toolchain ready. Verify:"
echo "  source $ENV_FILE && adb --version && android --no-metrics info"
echo
echo "Projects get sdk.dir automatically: scaffold.sh writes local.properties"
echo "for android/kmp platforms, so ./gradlew works without any env at all."
