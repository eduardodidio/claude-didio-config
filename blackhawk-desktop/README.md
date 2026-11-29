# Black Hawk Desktop

Tauri v2 companion app for **claude-didio-config**. Provides a lightweight desktop
interface for interacting with agents, monitoring the Kanban board, and receiving
native OS notifications.

## Prerequisites

- **Node.js** >= 18
- **npm** >= 9
- **Rust** toolchain (rustup) with stable channel (>= 1.75)
- **Tauri v2 CLI** (installed via `npm install` as a dev dependency)
- Platform-specific dependencies:
  - **Windows**: WebView2 (included in Windows 10/11)
  - **macOS**: Xcode Command Line Tools
  - **Linux**: `webkit2gtk-4.1`, `libappindicator3-dev`, `librsvg2-dev`

## Getting Started

```bash
# Install frontend dependencies
cd blackhawk-desktop
npm install

# Run in development mode (launches Tauri + Vite dev server on port 1420)
npm run tauri dev

# Build for production
npm run tauri build
```

### Using the Build Script

The project includes a build script with prerequisite validation:

```bash
# Validate everything without building (CI-friendly)
bin/didio-desktop-build.sh --check-only

# Full production build
bin/didio-desktop-build.sh

# Start dev mode
bin/didio-desktop-build.sh --dev
```

### Running the Smoke Test

```bash
# Run 15-assertion TAP validation suite
bash tests/F60-desktop-e2e.sh
```

## Project Structure

```
blackhawk-desktop/
  src/                  # React frontend (TypeScript + Tailwind)
    App.tsx             # Main app with 5-tab layout
    main.tsx            # React entry point
    index.css           # Tailwind + Didio dark theme
    components/         # UI components (Avatar, AlertBanner, ChatMessage, etc.)
    components/ui/      # Shared shadcn/ui primitives (badge, button, card, etc.)
    hooks/              # React hooks (useAlerts, useBoardState, useBlackhawkChat, etc.)
    views/              # Tab views (Chat, BoardMini, Alerts, SquadHealth, Settings)
    lib/tauriBridge.ts  # 11 Tauri invoke commands + 5 event listeners
    lib/types.ts        # TypeScript type definitions
    lib/utils.ts        # cn() utility
  src-tauri/            # Rust backend
    src/
      main.rs           # Tauri app setup, tray icon, window management
      lib.rs            # Module declarations
      commands.rs       # 11 IPC command handlers (chat, board, alerts, settings, squad)
      watcher.rs        # File watcher for live updates from agent logs
      notifications.rs  # Native OS notification bridge + tray state
    Cargo.toml          # Rust dependencies (tauri, serde, notify, tokio)
    tauri.conf.json     # Tauri configuration (window 400x600, tray icon)
    capabilities/       # Tauri v2 permission capabilities
    icons/              # App icons (icon.png, icon.ico, 32x32, 128x128)
  package.json          # Node dependencies + scripts
  vite.config.ts        # Vite config (port 1420 for Tauri dev server)
  tailwind.config.ts    # Tailwind with Didio theme tokens
  tsconfig.json         # TypeScript configuration (strict, path aliases)
```

## Features

- **Chat Tab**: Send messages to Black Hawk Alpha via Claude CLI bridge
- **Board Tab**: Kanban board mirroring pipeline state (BACKLOG/PLANNING/RUNNING/REVIEW/DONE)
- **Alerts Tab**: Real-time alerts from agent flags with severity badges
- **Squad Tab**: Squad health monitoring (Bravo/Charlie/Delta scanner statuses)
- **Settings Tab**: Silent mode, auto-launch, triage interval, window position
- **System Tray**: Click to toggle window, right-click for quick actions (triage, silent mode, quit)
- **File Watcher**: Live updates from agent log files with 500ms debounce

## Tauri IPC Commands

| Command | Description |
|---|---|
| `send_chat` | Send message to Alpha, get response via Claude CLI |
| `run_triage` | Trigger War Room triage |
| `promote_card` | Promote a War Room card to Standard Board |
| `execute_action` | Execute an arbitrary shell command |
| `get_board_state` | Read pipeline state files, return board cards |
| `get_alerts` | Read flag files, return alert list |
| `get_settings` | Read settings from `~/.claude-didio-config/blackhawk/settings.json` |
| `update_settings` | Merge-update settings |
| `get_chat_history` | Read JSONL chat log for a given date |
| `set_silent_mode` | Toggle silent mode (in-memory + persisted) |
| `get_squad_report` | Read latest squad-report JSON from logs/agents/ |

## Known Limitations

- Claude CLI must be on PATH for chat functionality
- `DIDIO_PROJECT_ROOT` env var should be set for correct path resolution
- Icon files are placeholder PNGs (replace with production assets before release)
