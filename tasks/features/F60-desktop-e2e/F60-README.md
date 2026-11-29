# F60 — Tauri Desktop E2E (Real Build + Smoke Test)

## Feature Goal

Validate the Black Hawk Desktop Tauri app end-to-end: fix all source-level
issues discovered during validation, create a build script with prerequisite
checks, and produce a comprehensive TAP smoke test suite. The desktop app
(F32+F34) has never been tested with a real build -- this feature ensures all
source files are correct, all imports resolve, configs are valid, and the app
can compile.

## Architecture Impact

- `blackhawk-desktop/src-tauri/` -- Rust backend fixes (missing command, crate features)
- `blackhawk-desktop/src/` -- TypeScript frontend (validation, no expected changes)
- `bin/didio-desktop-build.sh` -- new build script
- `tests/F60-desktop-e2e.sh` -- new TAP smoke test

## Wave Manifest

- **Wave 0**: F60-T01 (source validation + fixes)
- **Wave 1**: F60-T02 (build script), F60-T03 (smoke test)
- **Wave 2**: F60-T04 (diagrams + docs)

## Global Acceptance Criteria

- [ ] All discovered source issues are fixed
- [ ] `get_squad_report` Rust command exists and is registered
- [ ] `notify` crate features are cross-platform
- [ ] Build script exists with `--check-only` mode
- [ ] Smoke test passes with 10+ TAP assertions
- [ ] Desktop README is updated with build instructions
- [ ] Diagrams created: F60-architecture.mmd, F60-journey.mmd
- [ ] INDEX.md updated with F60 entries

## Diagrams

- `docs/diagrams/F60-architecture.mmd` -- validation + build pipeline
- `docs/diagrams/F60-journey.mmd` -- developer build journey
