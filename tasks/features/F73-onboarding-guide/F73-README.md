# F73 -- Onboarding Guide (Step-by-Step for New Teams)

**Status:** done

## Goal

Create a comprehensive onboarding guide that enables new teams to adopt the
claude-didio-config framework quickly. The guide is practical with step-by-step
instructions covering installation, configuration, first feature pipeline, board
system, agent hierarchy, customization, and troubleshooting.

## Deliverables

- `docs/onboarding/README.md` -- main onboarding guide (8 sections)
- `docs/onboarding/quick-reference.md` -- command cheat sheet (all didio subcommands)
- `docs/onboarding/example-didio-config.json` -- annotated example config
- `docs/diagrams/F73-architecture.mmd` -- system architecture diagram
- `docs/diagrams/F73-journey.mmd` -- onboarding journey diagram
- `tests/F73-onboarding-guide.sh` -- E2E tests (TAP format)

## Architecture Impact

Documentation-only feature. No code changes to the framework runtime.

## Wave Manifest

- **Wave 0**: F73-T01 (onboarding guide + quick reference + example config)
- **Wave 1**: F73-T02 (diagrams + tests + feature README + project README update)

## Acceptance Criteria

- [x] Onboarding guide covers all 8 sections (prerequisites through troubleshooting)
- [x] Quick reference lists all didio subcommands with examples
- [x] Example config is valid JSON with inline documentation
- [x] Architecture diagram shows full system from onboarding perspective
- [x] Journey diagram shows steps from clone to first feature
- [x] E2E tests validate document existence, config validity, command coverage
- [x] README.md updated with F73 entry

## Diagrams

- `docs/diagrams/F73-architecture.mmd` -- system architecture (CLI, agents, board, storage)
- `docs/diagrams/F73-journey.mmd` -- new team onboarding journey (5 phases)
