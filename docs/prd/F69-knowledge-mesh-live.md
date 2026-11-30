# PRD: F69 -- Knowledge Mesh Live

## Summary

Extends the existing Knowledge Mesh (F37) from manual export/import to
real-time sync of agent learnings across projects, with cross-project
pattern detection, practice drift analysis, and actionable recommendations.

## Problem

The existing mesh system (`didio mesh sync`) requires manual invocation
and operates in a batch export/import model. Teams with multiple projects
have no visibility into:

- Which projects have new learnings that haven't been shared
- Common patterns emerging across projects (same lesson learned repeatedly)
- Practice drift (one project adopts a practice that others haven't)
- Staleness of cross-project knowledge sharing

## Solution

### Mesh Live Scanners

Four scanners run in sequence, each producing typed findings:

1. **Sync Scanner** -- Compares learnings file modification times against
   the last known sync timestamp per project. Identifies out-of-sync
   projects and stale sync relationships.

2. **Pattern Scanner** -- Reads all bullet-point lessons from all registered
   projects. Detects:
   - Identical/near-identical lessons in 2+ projects (substring matching)
   - Recurring failure types (race condition, timeout, encoding, etc.)
   - Common tool/technique recommendations (file locking, atomic write, etc.)

3. **Drift Scanner** -- Compares practice sets across projects. Flags
   practices adopted by a majority of projects but missing in others,
   ranked by adoption ratio.

4. **Recommendation Scanner** -- Synthesizes findings from the other three
   scanners into actionable suggestions:
   - Drift adoption: "Project B should adopt practice X from Project A"
   - Pattern standardization: "Lesson Y common across 3 projects"
   - Staleness alert: "Project C has not synced in N days"

### Sync Executor

`mesh_live_sync_now` performs the actual import of new learnings sections
from registered projects into the current project. Updates the sync state
file to prevent duplicate imports.

### CLI

```
didio mesh live scan      # Detect sync needs + patterns (no actual sync)
didio mesh live sync      # Perform live sync now
didio mesh live patterns  # Human-readable cross-project patterns report
didio mesh live status    # Show sync status per project
```

Options: `--dry-run`, `--json`, `--once` (default).

### Configuration

New `mesh.live` block in `didio.config.json`:

| Key | Default | Description |
|-----|---------|-------------|
| `enabled` | `false` | Enable mesh live features |
| `sync_interval_minutes` | `15` | Interval for continuous mode |
| `pattern_detection` | `true` | Enable cross-project pattern detection |
| `drift_detection` | `true` | Enable practice drift detection |
| `auto_sync` | `false` | Auto-sync on scan (requires confirmation) |
| `min_pattern_occurrences` | `2` | Min projects for a pattern to be flagged |
| `stale_sync_days` | `7` | Days before a project is considered stale |

## Data Model

### Sync State (`logs/agents/mesh-sync-state.json`)

```json
{
  "projects": {
    "project-name": { "last_sync": "2026-11-30T12:00:00Z" }
  },
  "last_global_sync": "2026-11-30T12:00:00Z"
}
```

### Report (`logs/agents/mesh-live-report-*.json`)

```json
{
  "agent": "mesh-live",
  "report_id": "ML-20261130-120000",
  "timestamp": "2026-11-30T12:00:00Z",
  "scanners": {
    "sync_status": { "status": "warning", "findings": [...] },
    "patterns": { "status": "ok", "findings": [...] },
    "drift": { "status": "warning", "findings": [...] },
    "recommendations": { "status": "warning", "findings": [...] }
  },
  "overall_status": "warning",
  "summary": { "total_findings": 8, "critical": 0 }
}
```

## Non-Goals

- Real-time file watching (inotify/fswatch) -- uses polling model
- Automatic conflict resolution -- humans approve sync
- LLM-based semantic similarity -- uses substring matching

## Success Criteria

- 12 E2E tests passing in TAP format
- Scanners handle missing registry, unreachable projects, empty learnings
- War Room cards created with deduplication
- Reports capped at 50 (auto-prune oldest)
- Existing mesh config block preserved (additive only)

## Dependencies

- F37 (Knowledge Mesh) -- registry format, project structure
- F55 (Echo Agent) -- scanner library pattern
- War Room card system -- card creation with deduplication
