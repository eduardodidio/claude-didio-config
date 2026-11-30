# PRD: F98 — Safe Rollback Engine

## Overview
Automated rollback when a feature pipeline produces bad outcomes. Creates git savepoints before pipelines start, can revert all changes with preview and confirmation. Integrates with auto-healing as recovery action.

## Deliverables
1. **`lib/rollback-engine.sh`** — Core: `rollback_create_savepoint <FXX>` (git tag), `rollback_preview <FXX>` (show diff of what reverts), `rollback_execute <FXX>` (revert, requires confirmation flag), `rollback_list` (show savepoints), `rollback_verify <FXX>` (run tests post-rollback)
2. **`bin/didio-rollback.sh`** — CLI: `didio rollback preview <FXX>`, `didio rollback execute <FXX> --confirm`, `didio rollback list`
3. Scanner functions: `_rollback_scan_savepoints` (inventory), `_rollback_scan_stale` (old savepoints to clean), `_rollback_scan_candidates` (failed features eligible for rollback)
4. Guard: rollback ALWAYS requires `--confirm` flag (guardrails compliance)
5. Config: `rollback` block (enabled, auto_savepoint, require_confirmation, max_savepoints)
6. Tests: 12 TAP tests
7. Diagrams + README update
