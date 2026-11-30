# PRD: F84 -- Interactive TUI Dashboard

## Overview

Full-screen terminal dashboard built with Python curses that provides real-time
monitoring of pipelines, War Room cards, and squad health directly in the
terminal. Complements the browser-based board (`didio board`) with a
lightweight, zero-dependency alternative that works over SSH and in headless
environments.

## Problem

Operators monitoring multi-agent pipelines currently rely on the browser-based
board or manual log inspection. In SSH sessions, CI runners, or minimal
environments where a browser is unavailable, there is no visual monitoring
option.

## Solution

A Python curses application (`lib/tui-dashboard.py`) that reads the same JSON
state files used by the board and renders them in a tabbed terminal UI. A bash
scanner library (`lib/tui-manager.sh`) validates the environment, data sources,
configuration, and session state before launch.

## Components

### tui-dashboard.py (Python curses app)
- Full-screen terminal UI with multiple panels
- Pipeline status bar showing active/completed/failed pipelines
- War Room cards panel with priority and status
- Squad health panel aggregating agent reports
- Keyboard navigation: Tab between panels, r to refresh, q to quit
- Auto-refresh on configurable interval
- Dark and light theme support

### tui-manager.sh (Scanner library)
Four scanners following the standard didio scanner pattern:
1. **Environment Scanner** (`_tui_scan_environment`) -- Checks python3 and curses availability
2. **Data Sources Scanner** (`_tui_scan_data_sources`) -- Verifies pipeline state files, War Room cards, and squad reports exist
3. **Config Scanner** (`_tui_scan_config`) -- Validates `tui` block in `didio.config.json`
4. **Sessions Scanner** (`_tui_scan_sessions`) -- Checks for active/recent sessions

### didio-tui.sh (CLI entry point)
Entry point invoked by `didio tui`. Subcommands:
- `launch` (default) -- Start the curses dashboard
- `scan` -- Run environment readiness check
- `check` -- Quick verify python3 + curses
- `help` -- Show usage

## CLI Commands

```
didio tui              # Launch interactive dashboard
didio tui scan         # Check environment readiness
didio tui check        # Verify python3 + curses
didio tui help         # Show usage
```

## Configuration

In `didio.config.json`:

```json
"tui": {
  "enabled": true,
  "refresh_interval_seconds": 5,
  "theme": "dark",
  "min_terminal_width": 80,
  "min_terminal_height": 24,
  "show_help_on_start": false
}
```

## Data Sources

The TUI reads the same JSON files as the browser board:
- `logs/agents/pipeline-*.state.json` -- Pipeline status
- `logs/warroom/cards/*.json` -- War Room cards
- `logs/agents/squad-report-*.json` -- Squad health reports
- `logs/agents/scheduler-state.json` -- Proactive scheduler state

## Keyboard Shortcuts

| Key | Action |
|-----|--------|
| Tab | Next panel |
| Shift+Tab | Previous panel |
| r | Manual refresh |
| q | Quit |
| ? | Toggle help overlay |

## Test Coverage

12 E2E tests in TAP format (`tests/F84-interactive-tui.sh`):
- Library loading, Python3 availability, curses import
- Syntax validation, environment scanner, data sources scanner
- Config scanner, help output, report writer
- Card deduplication, CLI help, config entries

## Non-Goals

- Not a replacement for the browser board (complementary)
- No mouse support in this version
- No write operations (read-only monitoring)
