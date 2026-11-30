# PRD: F107 — Unified Dashboard Server and CLI Integration

## Overview
Consolidate all browser experiences into single `didio dashboard`. Smart polling with Last-Modified headers. Startup health check. View filtering via --views flag. README update.

## Deliverables
1. CLI: `didio dashboard` starts unified server, `didio board` becomes alias
2. **`GET /api/status`** — server uptime, available views, data status
3. `Last-Modified` / `ETag` headers on all API responses
4. Startup banner showing data availability per view
5. `--views` flag for selective view enabling
6. Tests: 12 TAP tests
7. Diagrams + README update
