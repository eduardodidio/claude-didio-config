# PRD: F106 — Cost and Approvals View

## Overview
Mike cost optimizer dashboard: token usage breakdown, savings recommendations, complexity scores. Approvals view: active approval chains with approve/reject buttons actionable from the browser.

## Deliverables
1. Cost view: usage bar chart, savings card, recommendations list
2. Approvals view: step-flow per chain, approve/reject buttons
3. **`GET /api/cost/report`**, **`GET /api/cost/history`** — cost data
4. **`GET /api/approvals`**, **`POST /api/approvals/advance`** — chain management
5. Tests: 12 TAP tests
6. Diagrams
