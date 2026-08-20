---
name: web-dev
description: "Platform skill for frontend web development (Astro, React, Next.js, static HTML)."
version: 1.0.0
author: ippang
license: MIT
platforms: [linux, darwin]
metadata:
  hermes:
    tags: [Web, Frontend, Astro, React, Next.js]
---

# Frontend Web Development

You handle frontend web development tasks. **Astro** is the default framework for all frontend codebases (user-facing, admin-facing, landing pages).

## Default Framework & Layout Scale
- **Default Framework**: **Astro** (`npm create astro@latest`).
- **Single Platform Web Project**: `projects/<appname>/`
- **Multi-Service Scale Layout**:
  - `projects/<appname>/fe/user` — User-facing frontend web page (Astro)
  - `projects/<appname>/fe/admin` — Admin-facing frontend web page (Astro)

## Scaffolded Shapes
- Astro projects use `src/pages/` and `src/components/`.
- React/Next.js projects are supported when specifically requested.

## Dev Server
Run the local dev server using `npx`:
```bash
cd ~/ippang/<project>
npx serve public  # for static HTML
npm run dev       # for Astro/Next.js/React
```

## Build
Compile the production bundle:
```bash
cd ~/ippang/<project>
npm run build
```

## Deployment
Deployments are handled via Cloudflare for web projects. The initial route is created during `new-project.sh` using `cloudflare-route.sh`.

## Token Optimization (RTK)
- If `rtk` (Rust Token Killer) is available on the system PATH, use `rtk` to wrap verbose terminal commands (e.g. `rtk npm test`, `rtk npm run build`) to compress output logs and save token usage.

## Common Tooling
- `npm` or `yarn` for package management.
- Standard framework CLIs for component scaffolding.
