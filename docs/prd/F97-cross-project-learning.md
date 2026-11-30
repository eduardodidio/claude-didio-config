# PRD: F97 — Cross-Project Learning (November Intelligence)

## Overview
Agent (November) aggregates agent learnings across multiple projects, detects recurring patterns (common failures, effective adjustments), and produces collective intelligence reports. Pre-seeds new projects with cross-project knowledge.

## Deliverables
1. **`lib/november-learning.sh`** — Scanner library: `_november_scan_patterns` (recurring issues), `_november_scan_effectiveness` (which learnings improve outcomes), `_november_scan_gaps` (projects missing common learnings), `_november_scan_seed` (generate seed for new projects)
2. **`bin/didio-november-learn.sh`** — CLI: `didio learn scan`, `didio learn patterns`, `didio learn seed <project-path>`, `didio learn export`
3. Global store: `~/.didio/global-learnings/` (cross-project, per-role aggregated learnings)
4. Pattern detection: regex + keyword frequency analysis on learning entries across projects
5. Config: `cross_learning` block (enabled, global_store_path, min_projects_for_patterns, auto_seed_on_sync)
6. Tests: 12 TAP tests
7. Diagrams + README update
