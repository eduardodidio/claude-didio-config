# PRD: F90 — Agent Telemetry

## Overview
OpenTelemetry-style tracing across pipeline stages. Every agent action produces a span with timing, context, and parent-child relationships. Enables deep pipeline performance analysis.

## Deliverables
1. **`lib/telemetry.sh`** — Core library:
   - `telemetry_start_span <trace_id> <span_name> [parent_span_id]` — Start a span, write to `logs/telemetry/traces/<trace_id>.jsonl`
   - `telemetry_end_span <trace_id> <span_id> [status]` — End span with duration
   - `telemetry_add_event <trace_id> <span_id> <event_name> [data]` — Add event within span
   - `telemetry_get_trace <trace_id>` — Read full trace
   - Trace format: `{trace_id, span_id, parent_span_id, name, start_time, end_time, duration_ms, status, events[], attributes{}}`
2. **Scanner functions**: `_telemetry_scan_traces` (report stats), `_telemetry_scan_latency` (P50/P90/P99 per span type), `_telemetry_scan_errors` (failed spans), `_telemetry_scan_critical_path` (longest path in trace)
3. **`telemetry_generate_waterfall`** — Generate waterfall view (text-based) showing span timeline
4. CLI: `didio telemetry scan`, `didio telemetry trace <id>`, `didio telemetry waterfall <id>`, `didio telemetry stats`
5. Config: `telemetry` block (enabled, retention_days, max_traces, sampling_rate)
6. Tests: 12 TAP tests
7. Diagrams + README update
