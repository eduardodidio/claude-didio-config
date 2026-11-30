# PRD: F93 — Microsoft Teams MCP Connector

## Overview
MCP connector for Microsoft Teams, following the same pattern as Slack (F62). Alpha sends alerts to Teams channels, receives commands via mentions.

## Deliverables
1. **`lib/teams-connector.sh`** — Core library following Slack connector pattern:
   - `teams_send_message <channel> <text>` — Send message via Teams webhook
   - `teams_send_card <channel> <card_json>` — Send Adaptive Card (rich formatting)
   - `teams_poll_mentions` — Poll for @blackhawk mentions (via mock server for V1)
   - `teams_parse_command <message>` — Parse Teams message into command
   - Mock server for testing (same pattern as Jira/Slack connectors)
2. **Scanner functions**: `_teams_scan_config` (validate webhook URL, bot token), `_teams_scan_connectivity` (check webhook reachable or mock), `_teams_scan_messages` (report sent/received counts), `_teams_scan_errors` (failed sends)
3. **Adaptive Card templates**: alert card, status card, pipeline summary card (JSON templates in `templates/teams/`)
4. CLI: `didio teams send <channel> <message>`, `didio teams scan`, `didio teams status`, `didio teams test` (send test message)
5. Config: `integrations.teams` block (enabled, webhook_url, bot_token, channel_alerts, channel_commands, mention_prefix, notify_on, poll_interval_seconds) — same structure as Slack
6. Tests: 12 TAP tests (mock server, send/receive, card formatting, config validation)
7. Diagrams + README update
