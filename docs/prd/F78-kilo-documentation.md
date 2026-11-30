# PRD: F78 -- Kilo Documentation Automation Agent

## Overview

Kilo is the eleventh member of the Black Hawk NATO phonetic squad,
specializing in documentation automation. It scans the project for
stale docs, generates API references and changelogs, and measures
documentation coverage per feature.

## Problem

As the project grows (40+ features), documentation drifts out of sync
with code. PRDs become stale, functions lack doc comments, changelogs
are manually maintained, and new features ship without required diagrams.
No automated system enforces doc freshness or coverage.

## Solution

A documentation agent (Kilo) with 4 scanners:

1. **Doc Freshness** -- Detects when source files are newer than their
   corresponding PRDs, flagging stale documentation.
2. **API Doc Generation** -- Inventories exported functions and CLI
   commands, flagging undocumented ones.
3. **Changelog Generation** -- Builds structured changelogs from git
   history and pipeline state files.
4. **Doc Coverage** -- Measures per-feature documentation completeness
   (PRD, architecture diagram, journey diagram, README mention).

## Acceptance Criteria

- [ ] Agent prompt at `agents/prompts/blackhawk-kilo.md`
- [ ] Library `lib/kilo-documentation.sh` with 4 scanners + report + cards
- [ ] CLI `bin/didio-kilo-docs.sh` with scan/changelog/api-docs/freshness
- [ ] Registered in `bin/didio` as `kilo` subcommand
- [ ] Config entries in `didio.config.json` (meta_agents + models)
- [ ] Squad Orchestrator integration with correlation
- [ ] 12 TAP tests in `tests/F78-kilo-documentation.sh`
- [ ] Architecture + journey diagrams
- [ ] README updated

## Non-Goals

- Automatic doc rewriting (Kilo detects gaps, does not auto-fix)
- External doc hosting integration (future feature)
