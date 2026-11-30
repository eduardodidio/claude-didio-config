# PRD: F96 — Workflow Templates

## Overview
Pre-built workflow templates for common engineering scenarios beyond the standard feature pipeline. Templates: bugfix (skip Architect), refactor (TechLead-first), migration (phased with rollback), hotfix (single-wave emergency), spike (Architect-only ADR).

## Deliverables
1. **`agents/workflows/bugfix-workflow.md`** — Skip Architect, Developer+QA only, fast-track
2. **`agents/workflows/refactor-workflow.md`** — TechLead-first review, no PRD required
3. **`agents/workflows/migration-workflow.md`** — Phased rollout with checkpoints
4. **`agents/workflows/hotfix-workflow.md`** — Single-wave emergency pipeline
5. **`agents/workflows/spike-workflow.md`** — Architect-only, produces ADR, no implementation
6. **`lib/workflow-templates.sh`** — Template registry: `workflow_list`, `workflow_describe <name>`, `workflow_apply <name> <FXX>`, `workflow_validate <name>`
7. **`bin/didio-workflow.sh`** — CLI: `didio workflow list`, `didio workflow use <name> <FXX>`, `didio workflow describe <name>`
8. Config: `workflows` block (enabled, custom_templates_dir, default_workflow)
9. Tests: 12 TAP tests
10. Diagrams + README update
