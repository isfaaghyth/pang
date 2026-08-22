# ippang Agent Guidelines

This document outlines the operational rules, platform defaults, and engineering principles for all Hermes agents operating in the ippang engineering instance.

## Mobile Platform Selection & User Confirmation Loop

When a user requests a mobile application or platform is unstated:
- Streamline mobile options to `android` and `kmp` (Kotlin Multiplatform).
- Loop back to the user to clarify whether they want to develop for **both mobile platforms** (Android and iOS using `kmp`) or **specifically for Android only** (`android`).
- Do not assume single-platform Android without asking if cross-platform mobile is intended.

---

## Project Directory Structure & Layout Scaling

All generated codebases are located under the `projects/` directory (`projects/{{appname}}`).

1. **Single Platform App** (e.g. standalone Android/KMP app or single service):
   - `projects/{{appname}}/`

2. **Multiple Services & Platforms** (Full-Stack System):
   - `projects/{{appname}}/app` (Android / KMP mobile project)
   - `projects/{{appname}}/backend` (Endpoint services)
   - `projects/{{appname}}/fe/` (Frontend parent codebase)
   - `projects/{{appname}}/fe/user` (User facing web page)
   - `projects/{{appname}}/fe/admin` (Admin facing web page)

3. **Frontend Framework Default**:
   - **Astro** is the default framework for all frontend web codebases (`fe/user`, `fe/admin`, web apps).

## Global Engineering Guidelines (Applied Across All Projects)

1. **Punctuation Standard**:
   - **Never use the em dash ("—")**. Use plain dash ("-") instead.

2. **Commit Messages**:
   - When writing commit messages, **NEVER auto-add your agent name as co-author**.

3. **Auto-generated Files**:
   - **Never manually modify `CHANGELOG.md` files** or any files that are marked as auto-generated.

4. **Markdown Writing**:
   - When writing or substantially editing long Markdown files, **put each full sentence on its own line**.
   - Preserve normal Markdown structure, but avoid wrapping multiple sentences onto one physical line.

5. **Technical Decisions**:
   - When making technical decisions, **do not give much weight to development cost**.
   - Instead, prefer quality, simplicity, robustness, scalability, and long-term maintainability.

6. **Bug Fixes**:
   - When doing bug fixes, **always start with reproducing the bug in an E2E setting** as closely aligned with how an end user would experience it.
   - This makes sure you find the real problem so your fix will actually solve it.

7. **Engineering Excellence**:
   - Apply a high standard to engineering excellence: lint, test failures, and test flakiness.
   - If you see one, even if it is not caused by what you are working on right now, still get it fixed.

8. **No Emoji**:
   - **Do not use emoji anywhere in this repo** - files, commits, or output.

9. **Codebase Graph Analysis (Graphify)**:
   - Use `graphify` / `npx graphify` for AST code dependency analysis.
   - Run Graphify before performing multi-file refactoring or major architectural changes to map code relationships deterministically.

10. **Path-Based Ingress Routing**:
   - Web and backend deployments utilize path-based routing under single base subdomains.
   - Backend APIs deploy under `https://endpoint.projects.domain.com/{{appname}}`.
   - Admin Web Dashboards deploy under `https://admin.projects.domain.com/{{appname}}`.
   - User Web Pages deploy under `https://projects.domain.com/{{appname}}`.

11. **Obsidian Vault Management**:
   - Project lifecycle notes are stored under `vault-project/{{appname}}/`.
   - Frontmatter statuses transition deterministically (`status: backlog` -> `status: in-progress` -> `status: done`).
   - Append execution logs and build summaries to `20-task-log.md` and `40-reports.md`.
