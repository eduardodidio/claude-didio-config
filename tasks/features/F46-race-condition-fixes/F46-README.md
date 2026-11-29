# F46 -- Race Condition Fixes + File Locking

**Status:** in-progress
**Origin:** War Room cards WR-20261127-006, WR-20261127-007, WR-20261127-008, WR-20261127-009

## Goal

Fix all TOCTOU race conditions in card ID generation, feature ID generation,
alert ID generation, and JSON read-modify-write operations across the codebase.

## Race Conditions Addressed

1. **Card ID collision** — concurrent `warroom add` (CLI, HTTP, squad, delta)
2. **Feature ID collision** — concurrent `blackhawk promote`
3. **Alert ID collision** — concurrent `alert_create`
4. **Assessment overwrite** — concurrent triage writes to same card JSON
5. **Card status overwrite** — concurrent `warroom move` / board HTTP move

## Solution

- `lib/filelock.py` — cross-platform locking primitives (mkdir-based lock,
  O_EXCL atomic create, atomic JSON write, locked read-modify-write)
- All ID generation uses O_EXCL retry loop (atomic create-or-fail)
- All JSON updates use locked read-modify-write pattern
- Feature directory creation uses `mkdir` atomicity

## Wave Manifest

- **Wave 0:** `lib/filelock.py` infrastructure
- **Wave 1:** Fix ID generation (card, feature, alert) with O_EXCL
- **Wave 2:** Fix read-modify-write with locked updates
- **Wave 3:** Concurrency tests
