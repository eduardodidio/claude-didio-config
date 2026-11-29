# F54 — Board Notification on New Impediment

**Status:** in-progress

## Goal

When new impediments (alerts) are created by the pipeline or Black Hawk autonomy loop, the board UI should proactively notify the user via browser notifications, in-board toast banners, and optional audio cues. Currently the user must manually check the Command Center tab or wait for the 10s auto-refresh cycle to discover new alerts.

## Architecture Impact

- **Frontend (board.html):** New JS notification subsystem tracking `lastKnownAlertIds`, browser Notification API integration, toast/banner component, Web Audio API beep, mute toggle with localStorage persistence.
- **No backend changes required** — the existing `/api/alerts` endpoint already returns all data needed. Detection is purely client-side by comparing alert IDs across refresh cycles.

## Wave Manifest

- **Wave 0**: F54-T01 (notification subsystem in board.html — browser notifications, toast, audio, mute toggle)
- **Wave 1**: F54-T02 (E2E test), F54-T03 (diagrams)

## Acceptance Criteria

1. Browser notification fires when new alert appears (if permission granted)
2. Toast notification appears in-board when new alert detected
3. Toast shows severity color coding (red/yellow/blue)
4. "View" button on toast navigates to Command Center tab (if collapsed, expands it)
5. Toast auto-dismisses after 10s
6. Mute toggle prevents audio cue (persisted in localStorage)
7. No notifications on first load (only on delta from previous refresh)
8. E2E test validates notification state via API + server-side alert creation

## Diagrams

- `docs/diagrams/F54-architecture.mmd` — data flow: refresh cycle -> delta detection -> notification dispatch
- `docs/diagrams/F54-journey.mmd` — user journey: alert created -> user notified -> user acts
