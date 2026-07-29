---
project: __PROJECT__
instance: ippang
type: architecture
tags: [ippang, architecture]
---

# __PROJECT__ — Architecture

## Stack

| Layer      | Choice | Rationale |
|------------|--------|-----------|
| Frontend   |        |           |
| Backend    |        |           |
| Database   |        |           |
| Hosting    |        |           |
| Analytics  |        |           |
| APM        |        |           |

## Decision log

<!-- Append-only. One entry per architectural decision, newest last. Never edit
     or delete a past entry — a superseded decision is superseded by a NEW
     entry that says so. The value of this file is the trail, not the summary. -->

### ADR-001 — <title>

- **Date:**
- **Status:** proposed | accepted | superseded by ADR-NNN
- **Context:** What forced a choice here?
- **Decision:** What was chosen.
- **Consequences:** What this makes easy, and what it makes hard.

## Diagram

```mermaid
graph LR
  client[Client] --> edge[Cloudflare Worker]
  edge --> api[API]
  api --> db[(Database)]
  api --> apm[SigNoz]
  client --> analytics[OpenPanel]
```
