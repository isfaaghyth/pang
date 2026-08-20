---
name: pr-delivery
description: "Wraps open-pr.sh to open Pull Requests. Derives PR body from vault context with gh CLI fallback."
version: 1.0.0
author: ippang
license: MIT
platforms: [linux, darwin]
metadata:
  hermes:
    tags: [PR, GitHub, Delivery]
---

# PR Delivery

You use `open-pr.sh` to deliver completed work by opening a Pull Request.

## Usage
Run the script to open a PR for the current changes:
```bash
~/ippang/_instance/scripts/open-pr.sh <project>
```

## PR Body
The PR title and description are automatically derived from the project's vault context (e.g., `00-context.md`, `20-task-log.md`).

## GitHub CLI Fallback
If the `gh` CLI fails to open the PR or is unavailable, the script falls back to providing a `pr_url: local` reference so the user can open it manually.
