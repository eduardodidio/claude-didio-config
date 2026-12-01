# PRD: F111 — Agent Papa (Project Sync Agent)

## Overview
New NATO agent "Papa" that syncs local project state to the remote Command Center and polls for pending actions to execute locally.

## Deliverables
1. `lib/agent-papa.sh` — sync, poll, loop commands
2. `didio papa sync` — one-shot snapshot push
3. `didio papa poll` — fetch and execute pending actions
4. `didio papa loop` — continuous sync+poll loop
5. Config: `blackhawk.command_center.{url, api_key, slug, interval}` in didio.config.json
6. Snapshot collector: health, pipelines, warroom, squad, alerts, cost, approvals, scheduler
7. `didio sync-command-center` alias
