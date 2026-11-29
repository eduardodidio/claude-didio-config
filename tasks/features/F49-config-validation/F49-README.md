# Feature F49 — Config Validation at Startup

**Status:** planned
**Owner:** @operator
**Priority:** HIGH

## Goal

Add a config validation step that runs on every `didio` CLI invocation
(before subcommand dispatch), reporting all missing keys, type mismatches,
and unknown keys upfront with clear diagnostics. A `--skip-validation`
flag allows bypassing for performance-sensitive paths. The validator is
a standalone bash library (`lib/validate-config.sh`) consumed by `bin/didio`.

## Architecture Impact

| Layer | Impact |
|-------|--------|
| `bin/didio` | Add validation call before `case "$SUBCMD"`, add `--skip-validation` flag parsing |
| `lib/validate-config.sh` | New file: schema definition + validation engine |
| `didio.config.json` | No changes (validated, not modified) |
| `tests/` | New E2E test with intentionally broken configs |

## Waves

- **Wave 0**: F49-T01, F49-T02 (validation library + CLI integration)
- **Wave 1**: F49-T03, F49-T04, F49-T05 (E2E tests + docs + diagrams)

## Dependency Graph

```
F49-T01 (validate-config.sh) ──→ F49-T03 (E2E tests)
F49-T02 (bin/didio integration) ─→ F49-T03 (E2E tests)
                                   F49-T04 (docs + diagrams)
                                   F49-T05 (README update)
```

## Global Acceptance Criteria

- [ ] Missing `project_name` at top level produces ERROR, command refuses to run (exit 1)
- [ ] Missing `models.architect` produces ERROR
- [ ] `parallelism.max_agents` as string "3" produces WARN (auto-coerced note)
- [ ] Unknown key `foo.bar` produces WARN (not error)
- [ ] Valid config produces no output, command runs normally
- [ ] `--skip-validation` bypasses all checks
- [ ] `DIDIO_SKIP_VALIDATION=1` env var also bypasses
- [ ] Validation runs in under 200ms on a valid config (no noticeable delay)
- [ ] E2E tests cover missing keys, wrong types, unknown keys, valid config, skip flag

## Diagrams

- `docs/diagrams/F49-architecture.mmd` — data flow: CLI -> validator -> dispatch
- `docs/diagrams/F49-journey.mmd` — user journey through validation pass/fail paths
