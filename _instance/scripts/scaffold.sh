#!/usr/bin/env bash
#
# scaffold.sh - generate a runnable starter app for a project.
#
#   ./scripts/scaffold.sh <project> <android|kmp|astro|react> [--i-confirm-mobile-cost]
#
# For android/kmp the mobile cost checkpoint applies: you must pass
# --i-confirm-mobile-cost, the same gate new-project.sh stops at. This is the
# step the orchestrator runs AFTER you confirm the platform over Telegram.
#
# Android output is a minimal Jetpack Compose "Hello, World" app that builds with
# the project's own ./gradlew. If a cached gradle is found on the machine, the
# wrapper is generated automatically so ./gradlew works immediately; otherwise
# open the project once in Android Studio (it regenerates the wrapper on import).

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck disable=SC1091
source "$ROOT/agents.conf"

NAME="${1:?usage: scaffold.sh <project> <android|kmp|astro|react> [--i-confirm-mobile-cost]}"
STACK="${2:?usage: scaffold.sh <project> <android|kmp|astro|react> [--i-confirm-mobile-cost]}"
CONFIRM="${3:-}"

PROJ_DIR="$IPPANG_ROOT/$NAME"
[ -d "$PROJ_DIR" ] || { echo "FATAL: no project dir $PROJ_DIR. Run new-project.sh first." >&2; exit 1; }

did()  { printf '    \033[32mdone\033[0m  %s\n' "$1"; }
step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }

# Sanitised package suffix: strip non-alphanumerics (a DNS-label project name
# like "my-app" is not a valid Java package segment).
PKG_SUFFIX="$(printf '%s' "$NAME" | tr -cd '[:alnum:]' | tr '[:upper:]' '[:lower:]')"
PKG="id.ghiath.$PKG_SUFFIX"
PKG_PATH="$(printf '%s' "$PKG" | tr '.' '/')"

scaffold_android() {
	case "$CONFIRM" in
		--i-confirm-mobile-cost) ;;
		*) echo "FATAL: android/kmp is native mobile - pass --i-confirm-mobile-cost to confirm past the cost checkpoint." >&2; exit 1 ;;
	esac
	step "Scaffolding Android (Jetpack Compose) hello-world -> $PROJ_DIR"

	# --- SDK path ----------------------------------------------------------
	local SDK=""
	if [ -f "$IPPANG_ROOT/_shared/android-env.sh" ]; then
		# shellcheck disable=SC1091
		SDK="$(. "$IPPANG_ROOT/_shared/android-env.sh"; echo "$ANDROID_HOME")"
	fi
	[ -n "$SDK" ] || SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
	printf 'sdk.dir=%s\n' "$SDK" > "$PROJ_DIR/local.properties"
	did "local.properties -> sdk.dir=$SDK"

	mkdir -p "$PROJ_DIR/gradle" \
	         "$PROJ_DIR/app/src/main/java/$PKG_PATH" \
	         "$PROJ_DIR/app/src/main/res/values"

	# --- version catalog ---------------------------------------------------
	cat > "$PROJ_DIR/gradle/libs.versions.toml" <<'TOML'
[versions]
agp = "8.7.3"
kotlin = "2.0.21"
coreKtx = "1.13.1"
activityCompose = "1.9.3"
composeBom = "2024.12.01"

[libraries]
androidx-core-ktx = { group = "androidx.core", name = "core-ktx", version.ref = "coreKtx" }
androidx-activity-compose = { group = "androidx.activity", name = "activity-compose", version.ref = "activityCompose" }
androidx-compose-bom = { group = "androidx.compose", name = "compose-bom", version.ref = "composeBom" }
androidx-ui = { group = "androidx.compose.ui", name = "ui" }
androidx-ui-tooling-preview = { group = "androidx.compose.ui", name = "ui-tooling-preview" }
androidx-material3 = { group = "androidx.compose.material3", name = "material3" }

[plugins]
android-application = { id = "com.android.application", version.ref = "agp" }
kotlin-android = { id = "org.jetbrains.kotlin.android", version.ref = "kotlin" }
kotlin-compose = { id = "org.jetbrains.kotlin.plugin.compose", version.ref = "kotlin" }
TOML

	# --- settings + root build --------------------------------------------
	cat > "$PROJ_DIR/settings.gradle.kts" <<EOF
pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories { google(); mavenCentral() }
}
rootProject.name = "$NAME"
include(":app")
EOF

	cat > "$PROJ_DIR/build.gradle.kts" <<'EOF'
plugins {
    alias(libs.plugins.android.application) apply false
    alias(libs.plugins.kotlin.android) apply false
    alias(libs.plugins.kotlin.compose) apply false
}
EOF

	cat > "$PROJ_DIR/gradle.properties" <<'EOF'
# Tuned for a small shared VPS: cap the daemon so a build cannot starve the box.
org.gradle.jvmargs=-Xmx2g -XX:MaxMetaspaceSize=512m
org.gradle.daemon=true
org.gradle.parallel=true
org.gradle.caching=true
kotlin.code.style=official
android.useAndroidX=true
android.nonTransitiveRClass=true
EOF

	# --- app module --------------------------------------------------------
	cat > "$PROJ_DIR/app/build.gradle.kts" <<EOF
plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
}

android {
    namespace = "$PKG"
    compileSdk = 35

    defaultConfig {
        applicationId = "$PKG"
        minSdk = 24
        targetSdk = 35
        versionCode = 1
        versionName = "0.1.0"
    }
    buildTypes {
        release {
            isMinifyEnabled = false
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures { compose = true }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.ui)
    implementation(libs.androidx.ui.tooling.preview)
    implementation(libs.androidx.material3)
}
EOF

	cat > "$PROJ_DIR/app/src/main/AndroidManifest.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application
        android:allowBackup="true"
        android:label="@string/app_name"
        android:theme="@android:style/Theme.Material.Light.NoActionBar">
        <activity
            android:name=".MainActivity"
            android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
    </application>
</manifest>
EOF

	cat > "$PROJ_DIR/app/src/main/res/values/strings.xml" <<EOF
<resources>
    <string name="app_name">$NAME</string>
</resources>
EOF

	cat > "$PROJ_DIR/app/src/main/java/$PKG_PATH/MainActivity.kt" <<EOF
package $PKG

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.tooling.preview.Preview

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            MaterialTheme {
                Surface(modifier = Modifier.fillMaxSize()) {
                    Greeting("$NAME")
                }
            }
        }
    }
}

@Composable
fun Greeting(name: String) {
    Text(
        text = "Hello, \$name 👋\nBuilt by the ghiath engineering agent.",
        modifier = Modifier.fillMaxSize().wrapContentSize(Alignment.Center),
    )
}

@Preview(showBackground = true)
@Composable
fun GreetingPreview() {
    MaterialTheme { Greeting("$NAME") }
}
EOF
	did "generated Compose app (package $PKG)"

	# --- gradle wrapper ----------------------------------------------------
	# Prefer a cached gradle on this machine to generate a working wrapper so
	# ./gradlew runs immediately. Fall back to a note if none is found.
	local GRADLE
	GRADLE="$(find "$HOME/.gradle/wrapper/dists" -type f -name gradle -path '*bin*' 2>/dev/null | sort -V | tail -1 || true)"
	if [ -n "$GRADLE" ] && [ -x "$GRADLE" ]; then
		( cd "$PROJ_DIR" && "$GRADLE" -q wrapper --gradle-version 8.14.3 --distribution-type bin >/dev/null 2>&1 ) \
			&& did "gradle wrapper generated (./gradlew ready)" \
			|| did "wrapper step skipped (open once in Android Studio to generate it)"
	else
		did "no cached gradle found - open in Android Studio once to generate the wrapper"
	fi
}

scaffold_web() {
	step "Scaffolding static web hello-world -> $PROJ_DIR"
	mkdir -p "$PROJ_DIR/public"
	cat > "$PROJ_DIR/public/index.html" <<EOF
<!doctype html>
<title>$NAME</title>
<h1>Hello from $NAME 👋</h1>
<p>Scaffolded by the ghiath engineering agent.</p>
EOF
	did "wrote public/index.html (serve with: npx serve public)"
}

case "$STACK" in
	android|kmp) scaffold_android ;;   # kmp starts from the android base for now
	astro|react|web) scaffold_web ;;
	*) echo "FATAL: stack must be android|kmp|astro|react" >&2; exit 1 ;;
esac

# Advance the vault note so the loop/reporting reflects reality.
NOTE="$ENG_VAULT/$NAME/00-context.md"
if [ -f "$NOTE" ] && command -v perl >/dev/null; then
	perl -i -pe 's/^status:.*/status: prototype-review/ if /^status:/' "$NOTE"
	did "note status -> prototype-review"
fi

echo
echo "Scaffolded '$NAME' ($STACK). Next:"
if [ "$STACK" = "android" ] || [ "$STACK" = "kmp" ]; then
	echo "  cd ~/ippang/$NAME && ./gradlew assembleDebug     # -> app/build/outputs/apk/debug/"
	echo "  (or open ~/ippang/$NAME in Android Studio and Run)"
else
	echo "  cd ~/ippang/$NAME && npx serve public"
fi
