# F61 — Confluence MCP Connector (ADR/Doc Sync)

## Status: DONE

## Summary

Bidirectional sync between local `docs/adr/*.md` and `docs/prd/*.md` files
and Confluence spaces. Follows the same architectural pattern as the Jira
connector (F56).

## Files Created

- `lib/confluence-connector.sh` — REST API client functions
- `lib/confluence-sync.sh` — Bidirectional sync logic
- `bin/didio-confluence.sh` — CLI interface
- `tests/F61-confluence-e2e.sh` — E2E tests (15 assertions, TAP format)
- `docs/diagrams/F61-architecture.mmd` — Architecture diagram
- `docs/diagrams/F61-journey.mmd` — User journey diagram

## Files Modified

- `bin/didio` — Added `confluence` dispatch entry and help text
- `didio.config.json` — Added `confluence` block under `integrations`
- `README.md` — Added F61 entry in the status section

## Architecture

### Config (`didio.config.json` under `integrations`)

```json
"confluence": {
  "enabled": false,
  "base_url": "",
  "space_key": "",
  "auth_method": "token",
  "parent_page_id": "",
  "sync_dirs": ["docs/adr", "docs/prd"],
  "sync_interval_minutes": 15,
  "page_prefix": "didio-"
}
```

### CLI Commands

| Command | Description |
|---------|-------------|
| `didio confluence status` | Show config and sync status |
| `didio confluence push <filepath>` | Push local doc to Confluence |
| `didio confluence pull <page_id>` | Pull Confluence page to local |
| `didio confluence link <filepath> <page_id>` | Link local doc to page |
| `didio confluence sync` | Bidirectional sync |

### Sidecar Meta Files

Each linked doc gets a `.confluence-meta.json` sidecar:

```json
{
  "page_id": "12345678",
  "version": 3,
  "last_sync": "2026-11-29T15:30:00Z",
  "filepath": "docs/adr/0001-initial-architecture.md"
}
```

### Environment Variables

| Variable | Description |
|----------|-------------|
| `CONFLUENCE_USER_EMAIL` | Email for token auth |
| `CONFLUENCE_API_TOKEN` | API token for token auth |
| `CONFLUENCE_PAT` | Personal access token for PAT auth |

## Test Results

15 TAP tests covering:
- File existence and structure (5 tests)
- Disabled mode behavior (4 tests)
- Mock mode and functional tests (6 tests)
