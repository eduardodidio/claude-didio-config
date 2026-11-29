# F55 — Echo Agent: Communications (NATO Squad Member)

**Status:** done

## Feature Goal

Create Black Hawk Echo, the Communications agent — the fourth NATO squad
member after Bravo (intelligence), Charlie (monitoring), and Delta (security).
Echo handles stakeholder communications: feature delivery reports, sprint
summaries, learnings digests, and stale card alerts. All follow the exact
same scanner pattern established by the existing squad.

## Architecture Impact

- **lib/echo-communications.sh** — new scanner library (4 scanners)
- **bin/didio-echo-comms.sh** — CLI entry point
- **bin/didio** — new `echo` dispatch entry
- **didio.config.json** — `meta_agents.blackhawk_echo` config block + model entry
- **lib/squad-orchestrator.sh** — Echo added to coordinated scan loop
- **agents/prompts/blackhawk-echo.md** — agent prompt

## Wave Manifest

- **Wave 0**: F55-T01 (config + agent prompt scaffolding)
- **Wave 1**: F55-T02 (scanner library), F55-T03 (CLI entry + dispatch)
- **Wave 2**: F55-T04 (squad integration), F55-T05 (E2E tests + diagrams)

## Acceptance Criteria

- [x] `didio echo scan` runs all 4 scanners and produces JSON report
- [x] `didio echo report` generates human-readable delivery report
- [x] `didio echo digest` generates learnings digest
- [x] Squad orchestrator includes Echo in coordinated scan
- [x] Stale card scanner detects cards older than configurable threshold
- [x] Config toggle: `blackhawk.squad.echo.enabled` (default true)
- [x] E2E tests covering all scanners + squad integration

## Diagrams

- `docs/diagrams/F55-architecture.mmd`
- `docs/diagrams/F55-journey.mmd`
