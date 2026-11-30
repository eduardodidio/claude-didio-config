# PRD: F91 — Natural Language Board

## Overview
Create War Room cards and interact with the board via natural language. Alpha interprets intent and executes the appropriate action.

## Deliverables
1. **`lib/nl-board.sh`** — Core library:
   - `nlb_parse_intent <text>` — Parse natural language into structured intent: action (create/promote/defer/archive/query/status), target (card/feature/board), parameters (title, priority, tags). Uses pattern matching (regex-based, no LLM needed for V1).
   - `nlb_execute_intent <intent_json>` — Execute the parsed intent via existing board APIs
   - `nlb_suggest_completion <partial>` — Suggest completions for partial input
   - Pattern library: "create a card about X" → create, "promote WR-123" → promote, "what's in the war room?" → query, "defer the stale cards" → defer, "show board status" → status, "prioritize X as high" → update priority
2. **Scanner functions**: `_nlb_scan_patterns` (report pattern coverage), `_nlb_scan_usage` (track NL command usage from logs), `_nlb_scan_failures` (unrecognized inputs), `_nlb_scan_suggestions` (recommend new patterns based on failures)
3. **`logs/agents/nl-board-history.jsonl`** — History of NL interactions (input, parsed intent, result)
4. CLI: `didio say <natural language text>`, `didio say --dry-run <text>`, `didio nl scan`, `didio nl patterns`, `didio nl history`
5. Config: `nl_board` block (enabled, fuzzy_matching, confidence_threshold, log_interactions)
6. Tests: 12 TAP tests (pattern matching accuracy for each action type)
7. Diagrams + README update
