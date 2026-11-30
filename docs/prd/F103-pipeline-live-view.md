# PRD: F103 — Pipeline Live View

## Overview
Pipeline view in the dashboard showing real-time pipeline stage progress. Horizontal stage-flow per pipeline with color-coded status. Detail panel with stage timings. Summary counters (running, done, failed, paused).

## Deliverables
1. Pipeline view section in `bin/dashboard.html` with horizontal card-per-pipeline layout
2. **`GET /api/pipelines/detail/<FXX>`** — enriched pipeline state with per-stage timing
3. **`GET /api/pipelines/history`** — last 20 completed pipelines
4. Tests: 12 TAP tests
5. Diagrams
