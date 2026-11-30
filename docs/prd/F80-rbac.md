# PRD: F80 -- RBAC (Role-Based Access Control)

## Summary

Add role-based access control to the didio framework, allowing operators to
assign roles to users and control which actions each role can perform. RBAC
ships OFF by default and supports both advisory (log-only) and enforcement modes.

## Problem

Currently all users of the didio framework have equal access to all actions.
In corporate environments with multiple operators, there is no way to restrict
who can start pipelines, create cards, or access audit reports. This creates
security and compliance gaps.

## Solution

### Permission Matrix

| Role      | Permissions                                                                 |
|-----------|-----------------------------------------------------------------------------|
| operator  | `*` (all actions)                                                           |
| developer | pipeline.start/pause/resume, card.create/view, board.view, squad.scan, agent.spawn |
| viewer    | card.view, board.view, squad.scan, report.view                              |
| auditor   | audit.*, report.view, card.view, board.view                                 |

### Modes

- **Disabled** (`rbac.enabled=false`): No checks, all actions allowed.
- **Advisory** (`enabled=true, enforce=false`): Checks run but always allow.
  Would-be denials are logged to stderr.
- **Enforcement** (`enabled=true, enforce=true`): Checks enforce permissions.
  Denied actions return exit code 1.

### Library: `lib/rbac.sh`

Core functions:
- `rbac_check <user> <action>` -- permission check
- `rbac_assign <user> <role>` -- assign role to user
- `rbac_current_user` -- resolve current user identity
- `rbac_list_roles` / `rbac_list_users` -- list definitions

Scanner functions (squad integration):
- `_rbac_scan_assignments` -- report assignments, flag invalid roles
- `_rbac_scan_permissions` -- flag overly permissive setups
- `_rbac_scan_violations` -- cross-check audit trail for unauthorized actions
- `_rbac_scan_hygiene` -- stale users, empty roles, missing definitions

### CLI: `bin/didio-rbac.sh`

Subcommands: scan, assign, check, list, roles, matrix.

### Config: `didio.config.json`

New top-level `rbac` block with enabled, enforce, default_role, roles, users.

## Success Criteria

- 12 TAP tests passing
- RBAC OFF by default (safe rollout)
- Advisory mode logs without blocking
- Enforcement mode blocks unauthorized actions
- Scanners detect overly permissive setups and audit trail violations
- War Room cards created for actionable findings (with dedup)

## Non-Goals

- Authentication (identity verification) -- out of scope
- Fine-grained resource-level ACL -- future enhancement
- UI for role management -- CLI only for now
