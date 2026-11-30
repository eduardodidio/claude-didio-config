# PRD: F94 — Telemetry Flame Chart (Lima Observability)

## Overview
Browser-based telemetry visualization served by the board server. Renders pipeline traces as interactive flame charts and waterfall diagrams. Clicking a span shows duration, status, events, and attributes. Trace list page with filtering.

## Deliverables
1. **`lib/telemetry-viz.sh`** — Generate flame chart HTML from trace JSONL. Functions: `telemetry_viz_generate <trace_id>` (builds self-contained HTML), `telemetry_viz_list` (all traces as JSON), `telemetry_viz_summary` (stats per trace)
2. **`bin/didio-telemetry-viz.sh`** — CLI: `didio telemetry viz [trace_id]` generates and opens HTML, `didio telemetry list` shows available traces
3. **Scanner functions**: `_lima_scan_traces` (trace inventory), `_lima_scan_slow_spans` (spans exceeding P90), `_lima_scan_error_rate` (error % per span type), `_lima_scan_depth` (trace depth distribution)
4. HTML output: self-contained single-file HTML with CSS flame chart (stacked bars, color-coded by status, hover for details). No external dependencies.
5. CLI: `didio telemetry viz <id>`, `didio telemetry list`, `didio lima scan`
6. Config: `telemetry.visualization` block (enabled, max_display_spans, open_browser)
7. Tests: 12 TAP tests
8. Diagrams + README update
