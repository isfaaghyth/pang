---
name: teardown
description: "Wraps teardown-project.sh to retire an abandoned project safely, guaranteeing isolation and protecting shared resources."
version: 1.0.0
author: ippang
license: MIT
platforms: [linux, darwin]
metadata:
  hermes:
    tags: [Teardown, Archive, Destroy, Lifecycle]
---

# Project Teardown

You use `teardown-project.sh` to retire an abandoned project. It is the exact inverse of `new-project.sh`.

## Usage
Run the script with the target project and mode:
```bash
~/ippang/_instance/scripts/teardown-project.sh <projectname> [--archive|--destroy]
```

## Modes
- `--archive` (default): Reversible. Removes the Cloudflare route, stops the project profile, deletes vectors from Qdrant. Code, vault notes, and remote databases are KEPT.
- `--destroy`: Irreversible. Performs the archive steps, plus deletes the local project directory and remote databases (Supabase/Railway). Requires manual confirmation.

## Knowledge Write-Back
When archiving, vault notes are moved to `_common/archived/` rather than deleted, preserving historical decisions and context.

## Scope Guarantee
The script is strictly scoped to the target project. It guarantees that the engineering vault database, the qdrant collection, the shared services, and the personal instances are untouched.
