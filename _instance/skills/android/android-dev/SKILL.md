---
name: android-dev
description: "Build, test, lint and package Android and Kotlin Multiplatform apps from the CLI on this headless VPS. Covers project scaffolding, gradlew, adb over the network, APK/AAB assembly. Use for any Android/KMP engineering task."
version: 1.0.0
author: ippang
license: MIT
platforms: [linux, darwin]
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
adb --version                    # confirms the toolchain is live
android --no-metrics info        # sdk path, version, connected devices
```

If that file does not exist, the SDK was never installed — tell the user to run
`~/ippang/_instance/scripts/install-android-sdk.sh` once, and stop. Do not try to
install the SDK yourself inside a project task.

`ANDROID_HOME`, `JAVA_HOME` and `adb` come from that file. For Gradle
specifically you usually do not even need the env: `scaffold.sh` writes
`local.properties` with `sdk.dir=...` into each project, which is all
`./gradlew` needs to find the SDK.

Always pass `--no-metrics` to `android`. It reports command and flag usage to
Google by default, and this is an unattended box.

## Token Optimization (`rtk`)

When `rtk` (Rust Token Killer) is available on the host PATH, wrap verbose Gradle / ADB / CLI commands with `rtk` (e.g. `rtk ./gradlew assembleDebug`, `rtk ./gradlew testDebugUnitTest`, `rtk adb devices`) to compress log outputs and minimize token consumption by 60–90%.

## Official guidance: `android docs` and `android skills`

Before guessing at an API, ask the Android Knowledge Base — it is current, and
your training data is not:

```bash
android --no-metrics docs search "edge to edge insets compose"
android --no-metrics docs fetch <kb-url>
```

There is also a library of official task skills (`android skills list`,
`android skills find <keyword>`) covering things like `testing-setup`,
`agp-9-upgrade`, `edge-to-edge`, `migrate-xml-views-to-jetpack-compose` and
`r8-analyzer`. `android skills add <name> --project <dir>` installs one into a
project. Use `find`/`list` to discover, and read the skill before acting on it.

## SDK packages

`android sdk` replaces hand-driven `sdkmanager`; it accepts licences itself and
is a no-op for anything already installed:

```bash
android --no-metrics sdk list <pattern>
android --no-metrics sdk install platforms/android-36 build-tools/36.0.0
android --no-metrics sdk update
```

## Scaffolding a new Android or KMP project

Do not hand-write a skeleton. `scaffold.sh` produces both shapes, already
carrying this instance's package id, memory ceiling and test wiring:

```bash
~/ippang/_instance/scripts/scaffold.sh <name> android --i-confirm-mobile-cost
~/ippang/_instance/scripts/scaffold.sh <name> kmp     --i-confirm-mobile-cost
```

**Android** comes from `android create` (the CLI's `empty-activity` template):
a single `app/` module on AGP 9, Compose, Navigation 3, an MVVM `ui/`+`data/`
split, and both `src/test/` and `src/androidTest/` populated.

**KMP** is written by this repo: `shared/` holds all the Compose Multiplatform
UI and targets android + iOS + wasmJs; `androidApp/` is a thin launcher.
They are separate modules on purpose — **since AGP 9 `com.android.application`
cannot be applied to the same module as `org.jetbrains.kotlin.multiplatform`**,
so `shared/` uses `com.android.kotlin.multiplatform.library` instead. Also note
AGP 9 applies Kotlin itself: adding `org.jetbrains.kotlin.android` now fails the
build.

There is no KMP option in `android create`, and the JetBrains KMP wizard at
kmp.jetbrains.com has no usable API (its download is a browser form posting an
opaque serialized spec), which is why this one is hand-written.

Prefer the project's own `gradlew` wrapper — never a system `gradle`, so the
build is reproducible. Keep the build self-contained: `local.properties` with
`sdk.dir=` (git-ignored, never committed), a pinned wrapper, and all versions in
`gradle/libs.versions.toml` rather than scattered across build files.

## The core loop

For anything you are going to report on, use the wrapper script — it runs the
right tasks for the project shape and reports to Telegram in one step:

```bash
~/ippang/_instance/scripts/build-report.sh <project> [variant]
```

Underneath, per shape:

```bash
cd ~/ippang/<project>

# android (single app/ module)
./gradlew assembleDebug          # -> app/build/outputs/apk/debug/
./gradlew testDebugUnitTest      # unit AND screenshot tests, one JUnit XML
./gradlew verifyRoborazziDebug   # compare previews against committed baselines
./gradlew recordRoborazziDebug   # accept the current previews as the baseline

# kmp (shared/ + androidApp/)
./gradlew :androidApp:assembleDebug
./gradlew :shared:testAndroidHostTest        # the only task that RUNS commonTest here
./gradlew :shared:wasmJsBrowserDistribution  # web bundle

./gradlew tasks --all            # when a task name is not what you expected
./gradlew lint                   # Android lint; report at app/build/reports/lint/
```

**iOS does not build on this box.** The KMP scaffold emits `iosApp/` and the
iOS framework targets, but linking Kotlin/Native for Apple needs macOS and
Xcode. On the VPS, build Android and web; say so plainly rather than reporting
an iOS failure as a code problem.

## Screenshot testing (Compose previews)

This is the one visual regression check a headless box can do, because
**Roborazzi renders through Robolectric on the JVM — no device, no emulator.**

The scaffold wires `io.github.takahirom.roborazzi` with its preview scanner, so
every `@Preview` in the app is captured automatically; there is no hand-written
screenshot test to keep in sync. Add a `@Preview` and it is covered on the next
run. Baselines are committed at `app/src/test/screenshots/`; a mismatch writes
`app/build/outputs/roborazzi/<name>_compare.png`, a labelled
`Reference | Diff | New` strip that `build-report.sh` sends to Telegram.

### Full-screen vs component screenshots

By default Roborazzi captures a preview at the composable's **measured** size, so
a screen made of `Text()` produces a strip of text, not a phone screen. A
`@Preview` that sets **both** `widthDp` and `heightDp` maps to Roborazzi's
`size()` option and renders a whole device canvas instead.

The scaffold defines two annotations for this in `DevicePreviews.kt`:

```kotlin
@PhonePreview       // 411x891dp -> a 1130x2450px phone screen
@PhoneDarkPreview   // the same, in dark mode
@Composable
fun HomeScreenPreview() { AppTheme { HomeScreen(...) } }
```

Choose deliberately:

- **`@PhonePreview` for screens.** You want to see layout, spacing and what the
  user actually sees.
- **A plain `@Preview` for components** — a button, a list row, a chip. A tight
  image makes the diff easy to read; padding it out to a phone screen just adds
  whitespace to compare.

Only add `@PhoneDarkPreview` once the screen genuinely reacts to the colour
scheme (it draws a `Surface` or a themed background). A screen of unstyled
`Text` renders identical pixels in both modes, so the second baseline proves
nothing and costs a slot in the Telegram album.

Density comes from the Robolectric config in `app/build.gradle.kts`
(`RobolectricDeviceQualifiers.Pixel5`, 2.75x). The Robolectric SDK there is
pinned to 35 on purpose: SDK 36 requires JDK 21 and the toolchain is 17.

A changed screenshot is not automatically a bug. If the UI change was intended,
re-record with `recordRoborazziDebug` and say that you did.

Do **not** reach for `com.android.compose.screenshot` (the official plugin).
On AGP 9 / Gradle 9 its task runs but discovers zero previews — Google removed
it from their own `android/androidify` sample for this reason.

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
to run the unit tests, screenshot tests and lint instead. Those three need no
device and cover most of what an instrumented run would have told you.

## Reporting

`build-report.sh` already writes the structured entry into the project's
`40-reports.md` and sends the summary, APK and screenshots to Telegram. Add
prose to `20-task-log.md` for what you attempted and why — the parts a script
cannot know. Keep secrets and full logs out of the vault; link the on-disk log
path instead.

## What NOT to do here

- Do not download an emulator or system image — it cannot run headless.
  Screenshot tests do not need one; that is the whole point of Roborazzi.
- Do not add `org.jetbrains.kotlin.android` to an AGP 9 project — AGP applies
  Kotlin itself and the plugin now hard-fails the build.
- Do not use a globally-installed `gradle`; always the project `./gradlew`.
- Do not commit `local.properties`, a keystore, or `.env`.
- Do not put SDK licenses or tokens into a vault note.
