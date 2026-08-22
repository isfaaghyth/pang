---
name: backend-dev
description: "Platform skill for backend development (Node.js, Python, Go)."
version: 1.0.0
author: ippang
license: MIT
platforms: [linux, darwin]
metadata:
  hermes:
    tags: [Backend, Node.js, Python, Go, API]
---

# Backend Development

You handle backend development tasks, building APIs and services using Node.js, Python, or Go.

## Supported Stacks
- **Node.js**: Express, Fastify, or plain HTTP.
- **Python**: FastAPI, Flask.
- **Go**: Standard library `net/http` or Echo/Gin.

## Dev Loop
Run the local dev server with auto-reload if available:
```bash
cd ~/ippang/<project>
npm run dev      # Node.js
uvicorn main:app # Python/FastAPI
go run main.go   # Go
```

## Database Patterns
Backend projects typically connect to Supabase (PostgreSQL) or Railway-provisioned databases. Connection strings are stored securely in `~/ippang/<project>/.env`.

## Infrastructure and Deployment
Infrastructure is managed during provisioning (e.g., Supabase/Railway creation). Backend deployments are typically containerized or deployed to serverless environments depending on the exact project spec.

## Token Optimization (`rtk`)
When `rtk` (Rust Token Killer) is available on the system PATH, wrap backend build/test/lint commands (e.g. `rtk go test ./...`, `rtk pytest`, `rtk npm test`, `rtk docker ps`) to compress verbose log outputs and save 60–90% token spend.
