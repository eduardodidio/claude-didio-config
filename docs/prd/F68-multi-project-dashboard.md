# PRD: F68 -- Multi-Project Dashboard

## Summary

Provide a unified dashboard that aggregates data from all projects registered
in the didio mesh registry, enabling operators to monitor multiple projects
from a single view.

## Problem Statement

The existing board system (`didio board`, port 8844) shows a single project's
War Room and Standard boards. Organizations running didio across multiple
repositories have no way to see cross-project status, velocity, health, or
War Room aggregation without switching between projects manually.

## Solution

A new `lib/multi-project-dashboard.sh` scanner library (following the
echo-communications.sh pattern) with four scanners:

1. **Project Discovery** -- reads the mesh registry to discover all
   registered projects, checks for pipeline activity, classifies as
   active/stale/unknown/unreachable.

2. **Velocity** -- for each discovered project, computes features delivered
   per week over a 14-day sliding window from pipeline state files.

3. **Health** -- reads the latest squad report per project, aggregates
   overall health status (ok/warning/critical).

4. **War Room** -- counts cards by status (incoming/triaging/promoted/
   deferred/done/archived) across all projects.

## Deliverables

- `lib/multi-project-dashboard.sh` -- source-only scanner library
- `bin/didio-multiproject.sh` -- CLI entry point
- `bin/didio` -- registered as `multiproject|mp` subcommand
- `didio.config.json` -- `multi_project` configuration block
- `tests/F68-multi-project-dashboard.sh` -- 12 TAP tests
- `docs/diagrams/F68-architecture.mmd` -- data flow diagram
- `docs/diagrams/F68-journey.mmd` -- user journey diagram
- Self-contained HTML dashboard with dark/light mode and auto-refresh

## CLI Interface

```
didio multiproject scan [--dry-run] [--json]
didio multiproject overview
didio multiproject dashboard [--port N]
didio mp scan              # alias
```

## Configuration

```json
"multi_project": {
  "enabled": false,
  "dashboard_port": 8855,
  "scan_interval_minutes": 30,
  "auto_discover": true,
  "registry_path": "~/.didio/mesh-registry.json",
  "max_projects": 20
}
```

## Non-Goals

- Real-time WebSocket updates (uses meta refresh at 30s)
- Drill-down into individual project boards (link out)
- Automated cross-project remediation

## Success Criteria

- All 12 TAP tests pass
- Dashboard renders correctly in modern browsers
- Graceful degradation when registry is missing or projects are unreachable
- No external CDN or resource dependencies in the HTML
