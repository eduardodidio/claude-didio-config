# PRD: F104 — Telemetry and Analytics View

## Overview
Embed flame chart visualization inline in dashboard. Add Analytics sub-tab with India velocity, bottleneck, and trend charts using inline SVG. API endpoints for trace data and analytics reports.

## Deliverables
1. Telemetry sub-view: inline canvas flame chart renderer
2. Analytics sub-view: SVG bar/line charts for velocity, bottlenecks, trends
3. **`GET /api/telemetry/traces`**, **`GET /api/telemetry/trace/<id>`** — trace data as JSON
4. **`GET /api/analytics/velocity`**, **`/bottlenecks`**, **`/trends`** — India report data
5. Tests: 12 TAP tests
6. Diagrams
