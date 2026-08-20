---
name: scaffold
description: "Wraps scaffold.sh to generate a runnable starter app for a project. Supports Android, Kotlin Multiplatform, Astro, React, and plain Web."
version: 1.0.0
author: ippang
license: MIT
platforms: [linux, darwin]
metadata:
  hermes:
    tags: [Scaffold, App, Android, KMP, Web, Astro, React]
---

# Scaffolding Projects

You generate runnable starter apps for new projects using the `scaffold.sh` script.

## Supported Platforms
The script supports generating scaffolding for the following platforms:
- `android`: Jetpack Compose, AGP 9, Navigation 3, MVVM, test source sets
- `kmp`: Compose Multiplatform (android + ios + wasmJs) plus androidApp launcher
- `astro`, `react`, `web`: Static web hello-world

## Prerequisites
Before scaffolding, the project directory must exist and be initialized via `new-project.sh`.

## Usage
Run the wrapper script:
```bash
~/ippang/_instance/scripts/scaffold.sh <project> <android|kmp|astro|react|web> [--i-confirm-mobile-cost]
```

## Mobile Cost Checkpoint
For native mobile platforms (`android` and `kmp`), prototyping costs are significantly higher than web.
Therefore, you **must** pass the `--i-confirm-mobile-cost` flag when scaffolding these platforms. This acts as a checkpoint confirming that the user has authorized the native mobile cost.
