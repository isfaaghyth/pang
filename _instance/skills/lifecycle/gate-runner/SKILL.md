---
name: gate-runner
description: "Wraps gate.sh to enforce security and infra gates before delivery."
version: 1.0.0
author: ippang
license: MIT
platforms: [linux, darwin]
metadata:
  hermes:
    tags: [Security, Infra, Gate, Validation]
---

# Gate Runner

You use `gate.sh` to validate the project against security and infrastructure requirements before delivery.

## Security Gate
- **Tier 1 (Deterministic)**: Static analysis, secret scanning, and linting.
- **Tier 2 (LLM)**: Semantic review of changes for business logic flaws or architectural violations.

## Infra Gate
Validates that the project's required infrastructure is provisioned and correctly configured (e.g., Cloudflare routes, Supabase databases).

## Usage
Run the script to execute the gates:
```bash
~/ippang/_instance/scripts/gate.sh <project>
```

## Exit Codes
- `0`: All gates passed.
- `>0`: One or more gates failed. The output will indicate which checks failed and require remediation.
