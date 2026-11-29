# F53 — Board Drag-and-Drop Card Movement

**Status:** done

## Goal

Add drag-and-drop card movement to the Live Kanban Board (`didio board` on
port 8844) using the HTML5 Drag and Drop API. Cards become draggable between
columns on both the War Room and Standard board views, with optimistic UI
updates and error rollback.

## Architecture Impact

- **Frontend (board.html):** New CSS for drag states, new JS for drag/drop
  event handlers, touch event handlers for mobile, optimistic DOM manipulation
  with rollback on API error.
- **Backend (didio-board-server.py):** No changes needed -- `/api/warroom/move`
  endpoint already exists and is used as-is.

## Wave Manifest

- **Wave 0**: F53-T01 (drag-drop CSS + JS + touch support in board.html)
- **Wave 1**: F53-T02 (E2E tests), F53-T03 (diagrams)

## Acceptance Criteria

- [x] Cards can be dragged between columns on War Room board
- [x] Cards can be dragged between columns on Standard board
- [x] Drop triggers API call (`POST /api/warroom/move`) and updates card status
- [x] Visual feedback during drag (opacity change, column highlight)
- [x] Failed API call reverts card to original column
- [x] Touch events work for mobile drag support
- [x] E2E test: programmatic move via HTTP verifies card status change
- [x] Diagrams: F53-architecture.mmd and F53-journey.mmd created

## Diagrams

- `docs/diagrams/F53-architecture.mmd` -- data-flow for drag-drop interaction
- `docs/diagrams/F53-journey.mmd` -- user journey for drag-and-drop
