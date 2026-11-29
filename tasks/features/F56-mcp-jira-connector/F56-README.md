# F56 — MCP Jira Connector: Bidirectional War Room <-> Jira Sync

**Status:** in-progress

## Feature Goal

Create an MCP-compatible Jira connector that enables bidirectional sync between
War Room cards and Jira issues. The integration must be fully testable with
mocks (no live Jira dependency), configurable but dormant when disabled, and
use only `curl` + `jq`/`python3` as external dependencies.

## Architecture Impact

- **Config layer:** `didio.config.json` gains `integrations.jira` block
- **Lib layer:** Two new libraries: `lib/jira-connector.sh` (REST client),
  `lib/jira-sync.sh` (sync logic)
- **CLI layer:** New `bin/didio-jira.sh` command set
- **Board server:** New `/api/jira/status` endpoint (read-only)
- **Data layer:** Card JSON gains optional `jira_key` field

## Wave Manifest

- **Wave 0**: F56-T01 (config + directory setup)
- **Wave 1**: F56-T02, F56-T03 (jira-connector.sh, jira-sync.sh)
- **Wave 2**: F56-T04, F56-T05 (CLI, board server endpoint)
- **Wave 3**: F56-T06, F56-T07 (mock server, E2E tests, diagrams)

## Global Acceptance Criteria

1. `didio jira status` shows config and connectivity (or "disabled")
2. `didio jira push <card_id>` creates a mock Jira issue from card data
3. `didio jira pull <jira_key>` creates a War Room card from mock issue
4. `didio jira link <card_id> <jira_key>` associates card to Jira issue
5. `didio jira sync` runs bidirectional sync
6. All commands are no-ops when `integrations.jira.enabled: false`
7. Status mapping is configurable
8. E2E tests with mock Jira server covering all commands
9. No external dependencies beyond curl + python3

## Diagrams

- `docs/diagrams/F56-architecture.mmd` — data flow between War Room, connector, Jira API
- `docs/diagrams/F56-journey.mmd` — user journey for sync operations
