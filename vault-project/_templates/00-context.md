---
# ---------------------------------------------------------------------------
# This frontmatter is the SOURCE OF TRUTH for the project's lifecycle.
# n8n polls the CouchDB changes feed for edits to `status` and mirrors them to
# Basecamp. Nothing else writes this field except the orchestrator and you.
# ---------------------------------------------------------------------------
project: __PROJECT__
instance: ippang            # never 'ghiath' - this tags the note as engineering
platform: __PLATFORM__      # web | mobile | backend
port: __PORT__              # nominal hermes port reserved for this project
created: __DATE__

# Lifecycle. Valid transitions, in order:
#   backlog -> in-progress -> infra-provisioning -> prototype-review
#           -> deployed | blocked | error | awaiting-confirmation
#
# Setting this to `in-progress` from `backlog` is what FIRES provisioning.
# Do not hand-edit it to `deployed`; the deploy step sets it after its own
# smoke test passes, and a hand-set value makes the vault lie to Basecamp.
status: backlog

# Set by the deploy step. Empty until then.
preview_url:
basecamp_project_id:

# Populated by the error handler after 3 failed webhook attempts.
error_reason:
tags: [ippang, project]
---

# __PROJECT__

## Concept

<!-- One paragraph. What is this, and who is it for? The orchestrator reads
     this verbatim as the brief, so vagueness here becomes vagueness in the
     scaffolding. -->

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
