# PRD: F102 — Unified Dashboard Shell and Navigation

## Overview
Refactor board.html into a multi-view SPA with tab-based navigation. Existing War Room and Standard Board become sub-tabs under "Board" top-level view. Add top-level nav for Board, Pipeline, Telemetry, Health, Squad, Cost, Approvals.

## Deliverables
1. **`bin/dashboard.html`** — Unified SPA with view-router (hash-based), shared CSS tokens, nav bar. Migrates existing board.html content into Board view pane.
2. **`bin/didio-board-server.py`** updated: `GET /` serves dashboard.html, `GET /api/views` returns available views
3. Tests: 12 TAP tests (server starts, nav tabs present, views API, hash routing, legacy endpoints work)
4. Diagrams + README update
