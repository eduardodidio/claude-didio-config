# PRD: F95 — Intelligent Cost Optimizer (Mike Cost)

## Overview
Agent (Mike) monitors token usage per pipeline stage and auto-selects the cheapest model tier capable of handling each task. Uses task complexity scoring to route simple tasks to Haiku, medium to Sonnet, complex to Opus. Tracks savings.

## Deliverables
1. **`lib/mike-cost-optimizer.sh`** — Scanner library: `_mike_scan_usage` (per-role token breakdown), `_mike_scan_savings` (potential vs actual cost), `_mike_scan_complexity` (task complexity scoring from task file size/description), `_mike_scan_recommendations` (model downgrade suggestions)
2. **`bin/didio-mike-cost.sh`** — CLI: `didio cost scan`, `didio cost optimize [--dry-run]`, `didio cost report`, `didio cost savings`
3. Complexity scorer: analyzes task files (line count, keyword density for complexity indicators) to classify as small/medium/large
4. Config: `cost_optimizer` block (enabled, complexity_threshold_opus, complexity_threshold_sonnet, track_savings)
5. Models config: `models` block gains `auto_optimize` flag; when true, Mike overrides per-task
6. Tests: 12 TAP tests
7. Diagrams + README update
