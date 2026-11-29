# F50 — Stale Pipeline State Detection + Cleanup

**Status:** planned

## Goal

Pipeline state files (`logs/agents/pipeline-FXX.state.json`) can get stuck in `running` status when a pipeline crashes, is killed, or the machine reboots. There is no mechanism to detect or recover from this. This feature adds stale pipeline detection to `didio pipeline-status`, a new `didio pipeline-cleanup` command to transition stale pipelines to `failed`, a heartbeat mechanism during long-running stages, a configurable timeout, and proper cleanup traps in test scripts that currently leak temporary files.

## Architecture Impact

| Layer | Files | Change |
|-------|-------|--------|
| Config | `didio.config.json` | Add `pipeline.stale_timeout_minutes` key (default 30) |
| CLI | `bin/didio` | Add `pipeline-cleanup` dispatch entry |
| Pipeline status | `bin/didio-pipeline-status.sh` | Add stale detection logic (compare `updated_at` age vs threshold) |
| Pipeline cleanup | `bin/didio-pipeline-cleanup.sh` (new) | New script: list/force-cleanup stale pipelines |
| Pipeline execution | `bin/didio-run-pipeline.sh` | Add heartbeat writes to `updated_at` during long-running stages |
| Tests (existing) | `tests/F13-tea-e2e.sh`, `tests/F15-pre-tool-unit.sh` | Add `trap EXIT` for temp file cleanup |
| Tests (new) | `tests/F50-stale-pipeline-e2e.sh` (new) | E2E: create fake stale states, verify detection + cleanup |

## Wave Manifest

- **Wave 0**: F50-T01, F50-T02 (config + heartbeat + cleanup traps -- scaffolding)
- **Wave 1**: F50-T03, F50-T04 (stale detection in status + new cleanup command)
- **Wave 2**: F50-T05 (E2E tests + diagrams)

## Global Acceptance Criteria

1. `didio pipeline-status` shows `STALE` indicator for pipelines with `status: running` and `updated_at` older than the configured threshold
2. `didio pipeline-cleanup` (dry-run) lists stale pipelines without modifying them
3. `didio pipeline-cleanup --force` transitions stale pipelines to `status: failed` with `error: stale_timeout`
4. `pipeline.stale_timeout_minutes` config key exists (default 30) and is respected
5. Pipeline heartbeat updates `updated_at` during wave execution (at minimum between waves)
6. `F13-tea-e2e.sh` and `F15-pre-tool-unit.sh` have proper `trap EXIT` cleanup for all temp files/dirs
7. E2E tests create synthetic stale state files, verify detection and cleanup behavior
8. `bash -n` passes on all new/modified shell scripts

## Diagrams

- `docs/diagrams/F50-architecture.mmd` — data flow: pipeline execution -> state file -> heartbeat -> status check -> stale detection -> cleanup
- `docs/diagrams/F50-journey.mmd` — user journey: operator checks status, sees STALE, runs cleanup
