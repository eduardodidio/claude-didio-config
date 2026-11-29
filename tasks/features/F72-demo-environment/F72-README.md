# F72 — Demo Environment (One-Click Presentation Setup)

**Status:** done

## Goal

Provide a single `didio demo` command that seeds realistic demo data (War Room
cards, pipeline states, alerts, agent reports) and starts the board server so
the 12-step leadership presentation demo script works out-of-the-box. Teardown
removes only DEMO-prefixed data, leaving real project data untouched.

## Architecture Impact

- **bin/didio-demo.sh** — new CLI subcommand (setup / start / teardown / reset / status)
- **lib/demo-seed.sh** — data seeding library (cards, pipelines, alerts, reports)
- **bin/didio** — new `demo` dispatch entry
- **didio.config.json** — no structural changes (demo overlays a backup)

## Wave Manifest

- **Wave 0**: F72-T01 (scaffolding + CLI dispatch)
- **Wave 1**: F72-T02, F72-T03 (seed library + demo manager)
- **Wave 2**: F72-T04, F72-T05 (E2E tests + diagrams)

## Acceptance Criteria

- [x] `didio demo setup` creates all demo data in <5 seconds
- [x] `didio demo start` launches board server with demo data
- [x] `didio demo teardown` removes only DEMO-* data
- [x] `didio demo reset` does clean restart
- [x] `didio demo status` shows running components
- [x] Board at localhost:8844 shows War Room with 8 cards in various states
- [x] Command Center shows 3 alerts with different states
- [x] Standard board shows 3 pipeline features in different stages
- [x] All demo data uses DEMO- prefix
- [x] Teardown never touches non-demo data
- [x] E2E test validates setup -> verify -> teardown -> verify clean

## Diagrams

- `docs/diagrams/F72-architecture.mmd` — component / data-flow
- `docs/diagrams/F72-journey.mmd` — user journey
