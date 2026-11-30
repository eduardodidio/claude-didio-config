# PRD: F100 — System Health Dashboard (Oscar Oversight)

## Overview
Single-pane-of-glass health view aggregating status from every subsystem: pipeline, agents, SLA, telemetry, tokens, scheduler, MCP connectors, plugins, auto-healing. Traffic light indicators and overall health score 0-100.

## Deliverables
1. **`lib/oscar-health.sh`** — Aggregator: `oscar_collect_health` (polls all subsystems via their scan functions), `oscar_compute_score` (weighted 0-100 score), `oscar_generate_report` (JSON), `oscar_generate_text` (terminal summary)
2. **`bin/didio-health.sh`** — CLI: `didio health` (terminal summary with colors), `didio health --json` (machine-readable), `didio health --watch` (continuous refresh)
3. Scanner functions: `_oscar_scan_pipelines` (active/stuck/failed), `_oscar_scan_agents` (agent availability), `_oscar_scan_integrations` (MCP connector status), `_oscar_scan_subsystems` (SLA, telemetry, healing, scheduler)
4. Subsystem checks: pipeline state, auto-healing status, SLA compliance, telemetry error rate, token budget, scheduler state, MCP connectors, plugin health, audit trail integrity
5. Config: `health` block (enabled, subsystem_weights, warning_threshold, critical_threshold)
6. Tests: 12 TAP tests
7. Diagrams + README update
