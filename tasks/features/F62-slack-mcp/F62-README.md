# F62 — Slack MCP Connector: Alerts + Commands

**Status:** done

## Feature Goal

Send Black Hawk alerts to Slack channels and receive commands via Slack mentions
(@blackhawk scan, @blackhawk status). Same architectural pattern as the existing
Jira connector (F56).

## Architecture Impact

- **Config layer:** `didio.config.json` gains `integrations.slack` block
- **Lib layer:** Two new libraries: `lib/slack-connector.sh` (REST client),
  `lib/slack-notify.sh` (notification + command polling logic)
- **CLI layer:** New `bin/didio-slack.sh` command set
- **Dispatch:** `bin/didio` gains `slack` subcommand

## Wave Manifest

- **Wave 0**: Config + directory setup
- **Wave 1**: slack-connector.sh, slack-notify.sh
- **Wave 2**: CLI (didio-slack.sh), dispatch entry in bin/didio
- **Wave 3**: E2E tests, diagrams, README update

## Global Acceptance Criteria

1. `didio slack status` shows config and connectivity (or "disabled")
2. `didio slack send "<msg>"` sends a message to alerts channel
3. `didio slack test` sends a test message for connectivity verification
4. `didio slack listen [--once]` polls for @blackhawk mentions
5. `didio slack notify` sends pending alert summary
6. All commands are no-ops when `integrations.slack.enabled: false`
7. Command parsing extracts commands from @blackhawk mentions
8. Supported commands: scan, status, approve, queue, help
9. E2E tests covering all commands and edge cases
10. No external dependencies beyond curl + python3

## Diagrams

- `docs/diagrams/F62-architecture.mmd` -- data flow between Alert Engine, Slack API, Command Routing
- `docs/diagrams/F62-journey.mmd` -- user journey for all slack operations
