# PRD: F105 — Health and Squad View

## Overview
Oscar health dashboard as web view: traffic-light indicators, weighted score 0-100, subsystem drill-down. Squad view: all 15 agents in a grid with status, last scan, finding counts.

## Deliverables
1. Health view: score gauge, subsystem cards, drill-down panel
2. Squad view: 4x4 agent grid with enabled/disabled badges
3. **`GET /api/health`** — computed health score + subsystem breakdown
4. **`GET /api/squad/full`** — all agents with latest report data
5. Tests: 12 TAP tests
6. Diagrams
