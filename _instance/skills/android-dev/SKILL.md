---
name: android-dev
description: "Build, test, lint and package Android and Kotlin Multiplatform apps from the CLI on this headless VPS. Covers project scaffolding, gradlew, adb over the network, APK/AAB assembly. Use for any Android/KMP engineering task."
version: 1.0.0
author: ippang
license: MIT
platforms: [linux]
metadata:
  hermes:
    tags: [Android, Kotlin, KMP, Gradle, Mobile, Engineering, adb]
---

# Android / KMP development

You build Android and Kotlin Multiplatform apps from the command line on a
headless VPS. There is no emulator and no display here — everything is Gradle,
lint, unit tests, and packaging. Instrumented (on-device) tests run against a
physical phone reached over `adb connect`, never a local emulator.

## Before anything: put the toolchain on PATH

Every Android task starts by sourcing the shared env file the installer wrote:

```bash
source ~/ippang/_shared/android-env.sh
adb --version        # confirms the toolchain is live
```

If that file does not exist, the SDK was never installed — tell the user to run
`~/ippang/_instance/scripts/install-android-sdk.sh` once, and stop. Do not try to
install the SDK yourself inside a project task.

`ANDROID_HOME`, `JAVA_HOME` and `sdkmanager`/`adb`/`gradle` come from that file.
For Gradle specifically you usually do not even need the env: `new-project.sh`
writes `local.properties` with `sdk.dir=...` into each Android project, which is
all `./gradlew` needs to find the SDK.

## Scaffolding a new Android or KMP project

Prefer the project's own `gradlew` wrapper once it exists — never a system
`gradle`, so the build is reproducible. To create a fresh project, in order of
preference:

1. **Kotlin Multiplatform** (the house default for mobile — Android + iOS from
   one codebase): use the KMP wizard output layout, or the
   `kotlin-multiplatform-library`/`org.jetbrains.kotlin.multiplatform` Gradle
   plugin. A minimal KMP app has `shared/`, `androidApp/`, and `iosApp/`.
2. **Android-only**: an `app/` module with the `com.android.application`
   plugin, `compileSdk 35`, `minSdk 24` unless told otherwise, Jetpack Compose
   for UI unless the user asks for XML views.

Always write these so the build is self-contained:

- `local.properties` with `sdk.dir=$ANDROID_HOME` (git-ignored — it is
  machine-specific; never commit it).
- `gradle/wrapper/gradle-wrapper.properties` pinned to a specific Gradle
  version, and commit the wrapper so `./gradlew` is reproducible.
- `gradle/libs.versions.toml` — use a version catalog, do not scatter versions
  across build files.

## The core loop

```bash
cd ~/ippang/<project>

./gradlew tasks --all            # discover what the project defines
./gradlew :app:assembleDebug     # build a debug APK
./gradlew testDebugUnitTest      # JVM unit tests (fast, no device)
./gradlew lint                   # Android lint; report at app/build/reports/lint/
./gradlew ktlintCheck detekt     # if the project configures them
```

Package for release:

```bash
./gradlew :app:bundleRelease     # AAB for Play (preferred distribution format)
./gradlew :app:assembleRelease   # APK, if a raw APK is needed
```

Release builds need signing config. Never hardcode a keystore password in a
build file or a note. Read it from the project's `~/ippang/<project>/.env`
(`ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`,
`ANDROID_KEY_PASSWORD`) and pass via `-P` properties or environment, exactly as
that file's threat model expects — those values never enter the vault.

## Build performance on a small VPS

This box has ~7.5GB RAM shared with both hermes instances. A default Gradle
daemon plus Kotlin compiler can starve it. Put this in the project's
`gradle.properties`:

```
org.gradle.jvmargs=-Xmx2g -XX:MaxMetaspaceSize=512m
org.gradle.daemon=true
org.gradle.parallel=true
org.gradle.caching=true
kotlin.incremental=true
```

If a build is OOM-killed (exit 137, or the box swaps hard), lower `-Xmx` to
`1536m` and set `org.gradle.workers.max=2` rather than fighting it.

## adb against a real device

No emulator. To run on hardware, the user tethers a phone reachable from the
VPS (a phone on the same tailnet/VPN, or `adb` over TCP/IP):

```bash
adb connect <device-ip>:5555
adb devices                      # confirm it shows up
./gradlew installDebug           # push the debug build
adb logcat --pid=$(adb shell pidof <app.package.id>)   # scoped logs
```

If no device is connected, do NOT attempt instrumented tests — say so and offer
to run the JVM unit tests and lint instead.

## Reporting

After a build, summarize into the project's vault notes: the Gradle task run,
pass/fail, the APK/AAB path under `build/outputs/`, and any lint/test failures
with the file:line. Keep secrets and full logs out of the vault — link to the
log path on disk instead.

## What NOT to do here

- Do not download an emulator or system image — it cannot run headless.
- Do not use a globally-installed `gradle`; always the project `./gradlew`.
- Do not commit `local.properties`, a keystore, or `.env`.
- Do not put SDK licenses or tokens into a vault note.
