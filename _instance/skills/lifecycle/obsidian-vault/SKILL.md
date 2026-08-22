# Obsidian Vault & Agentic Workflow Management

This skill teaches AI coding agents across any platform (Antigravity, Claude Code, Cursor, Codex, OpenCode, Aider) how to interact with your local Obsidian vault (`~/ippang/vault-project/`) and manage your agentic project lifecycle notes.

## Vault Structure & Notes

Each project in your workspace maintains a corresponding vault folder under `vault-project/{{appname}}/`:

- **`00-context.md`**: Primary project context, goal definition, and frontmatter status (`backlog`, `in-progress`, `done`).
- **`10-architecture.md`**: System design, component boundaries, framework decisions, and tech stack choices.
- **`20-task-log.md`**: Detailed chronological log of engineering actions, build runs, test results, and bug fixes.
- **`30-api.md`**: OpenAPI contract specifications, data schemas, and endpoint definitions.
- **`40-reports.md`**: Aggregated build summaries, APK delivery notes, and UI screenshot test reports.
- **`decisions.md`**: Architectural Decision Records (ADR) and technical trade-offs.

## Status Transitions

The AI agent updates the frontmatter of `00-context.md` during task execution:

1. **Backlog to In-Progress**: When a project is picked up for development, update `status: backlog` to `status: in-progress`.
2. **In-Progress to Done**: When code is built, verified, tested, and reported, update `status: in-progress` to `status: done`.

## Task Logging Rules

- Append task attempts, execution commands, file modifications, and build outcomes to `20-task-log.md`.
- Keep summaries inside the vault notes.
- Secrets, credentials, and full verbose build logs remain on disk and are never written to vault notes.
