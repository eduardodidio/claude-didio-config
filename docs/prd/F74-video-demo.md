# PRD: F74 -- Video Demo (Recorded Walkthrough for Async Sharing)

## Problem Statement

The didio framework has 42+ features, 411+ E2E tests, and a full NATO phonetic
agent squad -- but demonstrating this to stakeholders requires live sessions that
are hard to schedule and repeat. Async sharing of a recorded walkthrough would
let stakeholders review the framework at their own pace, reduce presentation
prep time, and provide a reusable artifact for onboarding.

## Solution

A scriptable demo recorder that:

1. Runs through demo scenarios step by step
2. Captures terminal output, timing, and exit codes per step
3. Attaches narration text and visual element markers
4. Generates a self-contained HTML replay with animated terminal display
5. Also generates markdown for documentation/PRs

## User Stories

**US-1:** As an operator, I want to record a demo session by running a script
so that I can share it without scheduling a live meeting.

**US-2:** As a stakeholder, I want to view an HTML replay at my own pace with
play/pause and speed controls so that I can focus on the parts I care about.

**US-3:** As an operator, I want pre-built demo scripts (full + quick) so that
I do not have to write scripts from scratch for common presentations.

**US-4:** As an operator, I want to manage and regenerate sessions so that I
can update recordings when the framework evolves.

## Architecture

- **Library:** `lib/demo-recorder.sh` -- source-only, following the
  echo-communications pattern
- **Demo Scripts:** `docs/demo-scripts/` -- pre-built scenario scripts
- **CLI:** `bin/didio-demo-record.sh` with subcommands: run, replay, list
- **Config:** `demo` block in `didio.config.json`
- **Data:** `logs/demo-sessions/<session>/` with metadata.json + step-NN.json

## Deliverables

- [x] `lib/demo-recorder.sh` -- recorder library with scanner functions
- [x] `docs/demo-scripts/full-walkthrough.sh` -- 12-step comprehensive demo
- [x] `docs/demo-scripts/quick-demo.sh` -- 5-step quick demo
- [x] `bin/didio-demo-record.sh` -- CLI entry point
- [x] CLI integration in `bin/didio` (merged into existing demo subcommand)
- [x] Config block in `didio.config.json`
- [x] `tests/F74-video-demo.sh` -- 12 TAP tests
- [x] `docs/diagrams/F74-architecture.mmd`
- [x] `docs/diagrams/F74-journey.mmd`
- [x] README update

## Success Criteria

- All 12 E2E tests pass
- HTML replay is self-contained (no external CDN/resources)
- Demo scripts work without starting actual servers
- Session data is JSON-based and git-friendly
