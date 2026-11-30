# PRD: F79 Audit Trail -- Immutable Action Log + Compliance Reports

## Problem

The didio framework orchestrates multi-agent pipelines, manages boards, creates
cards, runs squad scans, and performs auto-healing. For enterprise adoption, all
significant actions need an immutable, tamper-evident audit trail. Without this,
there is no way to answer "who did what, when, and why" after the fact, which is
a hard requirement for compliance-sensitive environments.

## Solution

An enterprise-grade audit trail system that logs every significant framework
action to a tamper-evident JSONL file. Each entry is linked to the previous via
SHA-256 hash chain, making any tampering detectable. Four scanners analyze the
trail for integrity, activity patterns, compliance gaps, and anomalies.

## Components

### 1. Library: `lib/audit-trail.sh`

Core logging API:
- `audit_log <actor> <action> <target> [detail]` -- append entry with hash chain
- `audit_log_change <actor> <action> <target> <before> <after>` -- log state change
- `audit_get_session_id` -- return current session identifier
- `audit_verify_chain` -- verify full hash chain integrity

Scanner functions:
- `_audit_scan_integrity` -- verify hash chain, detect tampering
- `_audit_scan_activity` -- action counts per actor, top actions
- `_audit_scan_compliance` -- paired action validation (start/end, triage/promote)
- `_audit_scan_anomalies` -- unknown actors, high rate, off-hours actions

Report generators:
- `audit_generate_compliance_report` -- human-readable compliance report
- `audit_generate_activity_report` -- human-readable activity summary
- `_audit_write_report` -- JSON report (max 50 with auto-pruning)
- `_audit_create_cards` -- War Room cards for findings

Main entry: `audit_scan_all [--dry-run]`

### 2. CLI: `bin/didio-audit.sh`

Subcommands: `scan`, `log`, `report`, `verify`, `tail`
Options: `--dry-run`, `--json`

### 3. Configuration: `didio.config.json`

New `audit` top-level block with: enabled, trail_file, max_entries,
rotation_strategy, hash_algorithm, log_actions, compliance_check_interval.

### 4. Storage

- Trail: `logs/audit/audit-trail.jsonl` (one JSON object per line)
- Reports: `logs/agents/audit-report-*.json` (max 50)

## Hash Chain Design

Each JSONL entry contains:
```json
{
  "seq": 1,
  "timestamp": "2026-11-30T10:00:00Z",
  "actor": "operator",
  "action": "pipeline.start",
  "target": "F79",
  "detail": "...",
  "session_id": "ses-12345-20261130100000",
  "prev_hash": "genesis",
  "hash": "<sha256 of seq+timestamp+actor+action+target+prev_hash>"
}
```

The first entry uses `prev_hash: "genesis"`. Each subsequent entry hashes the
previous entry's hash field, creating a tamper-evident chain.

## Logged Actions

pipeline.start, pipeline.end, pipeline.fail, card.create, card.promote,
card.defer, card.archive, agent.spawn, agent.complete, config.change,
heal.recovery, approval.grant, approval.deny

## Success Criteria

- 14 E2E tests passing
- Hash chain integrity verifiable with `audit_verify_chain`
- Tampered entries detectable by integrity scanner
- Compliance gaps (unpaired actions) reported
- War Room cards created for findings
- CLI operational with all 5 subcommands
