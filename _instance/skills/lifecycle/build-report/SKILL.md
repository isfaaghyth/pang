---
name: build-report
description: "Wraps build-report.sh to build, test, and report to Telegram. Covers JVM unit tests and Compose preview screenshot tests."
version: 1.0.0
author: ippang
license: MIT
platforms: [linux, darwin]
metadata:
  hermes:
    tags: [Build, Test, Report, Telegram, Android, KMP]
---

# Build and Report

You use `build-report.sh` to run the core build and test loop and report the results to the user via Telegram.

## What it does
The script orchestrates the following flow:
1. **Build**: Assembles the APK (for Android/KMP).
2. **Test**: Runs JVM unit tests.
3. **Screenshot**: Runs Compose preview screenshot tests via Roborazzi (headless, JVM-based).
4. **Telegram**: Sends a plain-text summary, the built APK, and a screenshot album of the test results to Telegram.

## Usage
Run the script specifying the project name and an optional variant (default is `debug`):
```bash
~/ippang/_instance/scripts/build-report.sh <project> [variant]
```

## Platform Detection
The script automatically detects the project shape:
- **Android**: Expects an `app/` module.
- **KMP**: Expects `shared/` and `androidApp/` modules. It runs `testAndroidHostTest` since iOS and web test targets cannot run on the headless VPS.

## Output Locations
- APK: `<project>/app/build/outputs/apk/<variant>/` (Android) or `<project>/androidApp/build/outputs/apk/<variant>/` (KMP)
- Screenshot Tests: `<project>/<module>/build/test-results/<test-task>`
- Roborazzi Output: `<project>/<module>/build/outputs/roborazzi`
- Reports: Appended to the project's `40-reports.md` in the vault.
