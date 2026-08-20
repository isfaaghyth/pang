---
# ---------------------------------------------------------------------------
# This frontmatter is the SOURCE OF TRUTH for the project's lifecycle.
# hermes-cron/project-tick.py watches this field and spawns the project agent
# on a transition. Nothing else writes it except the orchestrator and you.
# ---------------------------------------------------------------------------
project: __PROJECT__
instance: ippang            # never 'ghiath' - this tags the note as engineering
platform: __PLATFORM__      # web | mobile | android | kmp | backend
port: __PORT__              # nominal hermes port reserved for this project
created: __DATE__

# Lifecycle. Valid transitions, in order:
#   backlog → planning → awaiting-approval → in-progress → in-review
#          → qa → awaiting-merge → done
#          → blocked (from any failure or retry exhaustion)
#
# Legacy states (backward-compatible):
#   infra-provisioning, prototype-review, deployed, error, awaiting-confirmation
#
# Setting this to `in-progress` from `backlog` (or `awaiting-approval`) is
# what FIRES the builder agent. Human gates (awaiting-approval, awaiting-merge)
# can only be advanced by editing this note manually.
status: backlog

# --- Retry & dispatch control ---
granularity: app            # app | feature (default: app)
attempts: 0                 # incremented by orchestrator tick on each dispatch
max_attempts: 3             # retry cap prior to escalation to blocked

# --- Git & PR pipeline ---
branch:                     # populated upon transition to in-progress
pr_url:                     # populated upon transition to in-review

# --- Quality gates ---
gates_security: pending     # pending | pass | fail
gates_infra: pending        # pending | pass | fail
qa_result:                  # pass | fail | (empty)

# --- Failure tracking ---
blocked_reason:             # populated upon failure/escalation
error_reason:               # legacy: populated by tick after spawn failures

# --- Cost governance ---
token_budget_usd: 25        # soft spending limit per project

# --- Deploy & preview ---
preview_url:                # set by the deploy step
tags: [ippang, project]
---

# __PROJECT__

## Concept

<!-- One paragraph. What is this, and who is it for? The orchestrator reads
     this verbatim as the brief, so vagueness here becomes vagueness in the
     scaffolding. -->

## Acceptance Criteria

<!-- Checklist the QA agent uses to verify completeness. Be specific:
     each criterion should be testable. -->
- [ ] Core feature is functional
- [ ] App compiles and runs without errors
- [ ] UI follows platform conventions (Material3 for Android, etc.)

## Constraints

<!-- Budget, deadline, must-use technologies, things explicitly out of scope. -->

## Secrets

Secrets for this project live at `~/ippang/__PROJECT__/.env` (mode 600).

**Never paste a key, token or connection string into this note.** This vault
replicates to CouchDB and from there to every device subscribed to the `ippang`
database. A secret written here lands on your phone's filesystem and stays in
CouchDB's revision history, where deleting the note does not remove it.

Reference them by name instead:

| Purpose  | Variable            | Location                       |
|----------|---------------------|--------------------------------|
| Database | `DATABASE_URL`      | `~/ippang/__PROJECT__/.env`    |
| Analytics| `OPENPANEL_CLIENT_ID`| `~/ippang/__PROJECT__/.env`   |
| APM      | `SIGNOZ_INGESTION_KEY`| `~/ippang/__PROJECT__/.env`  |

## Links

- Repo: `~/ippang/__PROJECT__/`
- Architecture: [[__PROJECT__/10-architecture]]
- Task log: [[__PROJECT__/20-task-log]]
- API: [[__PROJECT__/30-api]]
- Reports: [[__PROJECT__/40-reports]]
- Decisions: [[__PROJECT__/decisions]]
