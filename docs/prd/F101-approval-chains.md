# PRD: F101 — Approval Chains

## Overview
Structured multi-step approval workflows for sensitive operations. Configurable chains: e.g., "production deploy requires TechLead, then Hotel security, then operator sign-off." Integrates with RBAC (F80).

## Deliverables
1. **`lib/approval-chain.sh`** — Core: `approval_create_chain <operation> <steps_json>` (create chain instance), `approval_advance <chain_id> <approver> <decision>` (approve/reject step), `approval_status <chain_id>` (show progress), `approval_timeout_check` (escalate expired steps), `approval_list` (all active chains)
2. **`bin/didio-approval-chain.sh`** — CLI: `didio approval create <operation>`, `didio approval status [chain_id]`, `didio approval approve <chain_id>`, `didio approval reject <chain_id> [reason]`, `didio approval list`
3. Pre-built chain definitions: `production-deploy` (3 steps), `security-change` (2 steps), `infrastructure-change` (2 steps)
4. Scanner functions: `_approval_scan_pending` (pending approvals), `_approval_scan_expired` (timed out), `_approval_scan_history` (completion rate and avg time)
5. Storage: `logs/approvals/` (chain state JSON files)
6. Config: `approval_chains` block (enabled, chains map, default_timeout_minutes, escalation_on_timeout)
7. Tests: 12 TAP tests
8. Diagrams + README update
