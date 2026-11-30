# PRD: F64 -- Foxtrot Engineering Agent

## Summary

Foxtrot is the sixth member of the Black Hawk NATO phonetic squad, specializing
in Engineering. It merges Architect + Developer capabilities into a single
planning+execution agent for quick tasks, quick fixes, and refactoring.

## Problem Statement

The current pipeline (Architect -> Developer -> TechLead -> QA) is designed for
full features but is heavyweight for small tasks like fixing typos, resolving
TODO items, or validating plan consistency. Quick fixes and tech debt items
accumulate in the War Room without a dedicated agent to triage and act on them.

## Goals

1. Detect quick-fix candidates in War Room cards and backlog
2. Monitor code health (TODO/FIXME/HACK patterns)
3. Validate architect plans for consistency before pipeline execution
4. Check implementation readiness (prerequisites met)
5. Integrate with Squad Orchestrator for coordinated scanning
6. Create actionable War Room cards for findings

## Non-Goals

- Foxtrot does NOT autonomously fix code (auto_quickfix=false by default)
- Foxtrot does NOT replace the full pipeline for large features
- Foxtrot does NOT modify plans -- it only validates them

## Architecture

### Scanner Library: `lib/foxtrot-engineering.sh`

Source-only bash library with 4 scanners:

| Scanner | Function | Data Sources | Output |
|---------|----------|--------------|--------|
| Quick Fix Detection | `_foxtrot_scan_quickfix` | War Room cards, task briefs | Quick-fix candidates |
| Code Health | `_foxtrot_scan_codehealth` | lib/*.sh, bin/*, agents/prompts/*.md | TODO/FIXME/HACK counts |
| Plan Validation | `_foxtrot_scan_plans` | tasks/features/*/plan.json | Missing refs, orphan deps |
| Implementation Readiness | `_foxtrot_scan_readiness` | plan.json + pipeline states | Ready/not-ready features |

### CLI: `bin/didio-foxtrot-scan.sh`

Subcommands: `scan`, `health`, `readiness`
Options: `--dry-run`, `--continuous`, `--once`, `--json`

### Squad Integration

Foxtrot is registered in `lib/squad-orchestrator.sh` alongside Bravo, Charlie,
Delta, and Echo. Cross-scanner correlation pattern: quick-fix items + code
health issues = tech debt accumulating.

## Configuration

```json
{
  "meta_agents": {
    "blackhawk_foxtrot": {
      "enabled": true,
      "monitoring_interval_minutes": 15,
      "auto_quickfix": false,
      "codehealth_patterns": ["TODO", "FIXME", "HACK", "XXX"]
    }
  }
}
```

## Success Criteria

- [ ] All 4 scanners produce valid JSON findings
- [ ] Report writer creates well-structured JSON reports
- [ ] Card creator deduplicates by title
- [ ] CLI responds to help and subcommands
- [ ] Squad orchestrator includes Foxtrot in coordinated scans
- [ ] Config entries present in meta_agents, models, models_economy
- [ ] 12 E2E tests passing
- [ ] Graceful degradation on missing data directories

## Dependencies

- `lib/didio_filelock.py` for card creation (atomic writes)
- `bin/didio-config-lib.sh` for configuration loading
- `lib/squad-orchestrator.sh` for squad integration
- Python 3 for inline scanners

## Timeline

Sprint 6 (Phase 5) -- parallel with F65 (Golf).
