# Architect Agent Learnings

## F06 — 2026-04-18

**What worked:** Wave structure mirrored the plan's logical phases (config, migration, prompt update + spawn, integration test + benchmark + docs, ADR) with explicit dependency arrows in the F06-README manifest. Wave 2 had 5 parallel-safe tasks (T04–T08 each editing different files) — paid off in execution speed without collisions.

**What to avoid:** Planning a refactor based on "the plan says cat X" without verifying the actual code path. The original plan referenced removing `cat memory/agent-learnings/` from the spawn script, but the injection was via a prompt instruction, not a `cat` in bash. Pivoted to "edit prompt templates + add sentinel substitution" — but the architect should have caught the mismatch in the planning phase by reading the spawn script directly.

**Pattern to repeat:** When planning any feature that touches `bin/didio-config-lib.sh`, include a task that flips `didio-spawn-agent.sh` to prefer project-local lib resolution (`PROJECT_ROOT/bin/didio-config-lib.sh`) over `${DIDIO_HOME}` if not already done. One-time change, compounds across every future feature that evolves the lib.

## F09 — 2026-04-25

**What worked:** Wave 0 as a blocking serial gate (scan-exclusion investigation + decision doc + scaffolding) was the right call — T03, T05, and the test file all depended on a binary Branch A/B decision. No rework because the dependency was explicit.

**What to avoid:** Writing user-facing eligibility docs that list criteria the script doesn't enforce. `archive/README.md` originally had 3 eligibility criteria; `has_passed_qa()` only checked 2. The third ("no planned tasks") was aspirational. Rule: every criterion in a user-facing eligibility doc must have a matching code check, or be marked explicitly as "(not yet enforced)". Aspirational criteria erode trust when users find the gate doesn't actually block.

**Pattern to repeat:** When a Wave-0 task produces a machine-readable decision line (read by downstream scripts via awk/grep), name it precisely: `## Decision` section with a first-non-empty line that is a valid case-match token (e.g., `gitignore-only`, `settings.json: <field>`). Document this contract in the Wave-0 task's "Dev Notes" so downstream tasks don't have to infer the format.

## F07 — 2026-04-20

**What worked:** Wave 0 front-loaded the schemas + config block + `DIDIO_RUN_ID` export before any hook could consume them. Zero stalls during subsequent waves because every downstream script found its contract already in place. Brief-as-task-zero pattern (the handwritten `_brief.md`) gave the Architect enough context to decompose cleanly without re-exploring.

**What to avoid:** Skipping the mandatory 2-diagram check. The Architect spec says "two diagrams per feature, non-negotiable" — F07 shipped without them and the TechLead caught the gap (had to create inline during review). Plan files should include a diagram subsection as a first-class deliverable, not an afterthought in a task's Dev Notes.

**Pattern to repeat:** When planning a feature that adds a gating hook (anything that can deny tool calls via matcher "*"), include a Wave 0 task for the staleness guard — not an optional feature, a mandatory defensive layer. Any on-disk state a hook reads needs a `max_age_secs` config with sensible default (300s here) and a mtime-based skip.

## F10 — 2026-04-26
**What worked:** Wave manifest with explicit serial gates (Wave 0 blocking, Wave 3 sequential) prevented dependency violations across 13 tasks. Report-spec as a shared contract between agent (writer) and slash command (parser) let both sides evolve independently without coordination.

**What to avoid:** Implicit file dependencies not captured in the Wave manifest. If task B's AC requires file X to exist, task A (the owner of X) must list X in "Files touched" AND the README dependency graph must include an explicit arrow A→B. Silent implicit dependencies become discovered-at-T10 surprises. Also: sanity/debug FORCE overrides (e.g. `DIDIO_READINESS_FORCE=1`) should be specced in the prompt task (Wave 1) when the Wave 3 task that needs them is already planned — not added retroactively to a `done` task.

**Pattern to repeat:** Add a Wave-completion pre-check before TechLead: every task from Wave 0–N should be `Status: done`; any exception must be explicitly flagged in the TechLead spawn call. This mirrors what the readiness gate does for plans — do the same for execution completeness.

## F11 — 2026-04-26
**What worked:** Explicit parallelism constraints in the wave manifest (T02-T05 touch distinct files, no overlap) prevented conflicts during parallel Wave 1 execution. Architecture-layer table (listing exactly which files each task touches) is the right artifact for complex multi-file features.

**What to avoid:** Under-constrained briefs for complex slash-command features — Architect ran 3 times (2 failures, 1 kill) on F11 before converging. For features that are "orchestration-only" (no code, only templates + slash commands), the brief should enumerate the exact files to create/edit and the expected diff at a high level. Vague briefs lead to planning cycles.

**Pattern to repeat:** For slash-command features: make the question template the single source of truth (not the command body) and cite it in the brief explicitly. This keeps the command body lean and the template independently editable — which the AC structure can then verify via negative grep.

## F12 — 2026-04-27

**What worked:** Sharding contract as a self-validating output — requiring each generated task to cite ≥1 shard in `## Dev Notes` lets structural smoke tests verify sharding correctness without a live model run. The opt-in threshold trio (`enabled`, `brief_lines_threshold`, `task_count_threshold`) is the right shape for Tier 2 features: small features pay zero overhead.

**What to avoid:** Omitting the kill-switch paths from the architecture diagram. All three gateways (sharding.enabled, brief_lines_threshold, task_count_threshold) must appear in the diagram — a reviewer who only reads the diagram should be able to understand every opt-out path.

**Pattern to repeat:** When introducing a sharded brief, write `_brief/00-overview.md` as the always-read summary and `NN-<component>.md` as component shards. Every generated task's `## Dev Notes` must cite the relevant shard(s). This is programmatically verifiable and prevents context bloat in Developer/QA agents that only need one component.

## F13 — 2026-04-27

**What worked:** Reusing F10 (check-readiness) as the structural template for TEA (same role registration pattern, same slash-command shape, same pipeline gate) reduced implementation scope significantly. Wave 1 parallelism with 4 tasks touching strictly disjoint files prevented conflicts.

**What to avoid:** Spec'ing a pre-Wave gate across two separate tasks (T06 for `create-feature`, T07 for `didio`) — the T06 developer added the gate only to `didio.md`. Both commands are pipeline entry points; gates must land atomically. When planning a multi-entry-point gate, make it a single task or add an explicit cross-task consistency requirement to both.

**Pattern to repeat:** Opt-in pre-Wave gate shape: `(config.enabled=false default) + (env-var bypass DIDIO_X_SKIP=1) + (forward-compat marker for coordinating sibling feature)`. This triple is portable to any future pre-Wave gate. New role registration must cover all 4 locations atomically: `didio-spawn-agent.sh`, `bin/didio`, `didio-sync-project.sh`, both config files.

## F15 — 2026-04-27

**What worked:** The minimum viable fix for the sensitive-file bypass was `--allowedTools` explicit list passed to `claude -p`, combined with `DIDIO_AGENT=1` as a sentinel env var exported by spawn-agent. The sentinel is cheap, composable, and lets any future hook branch on "spawned vs interactive" without adding new infrastructure. The post-exec JSONL error parser (override exit code to 2 when any `tool_result.is_error=true`) is the correct ground-truth layer — do not rely on CLI exit code in any spawn-style wrapper.

**What to avoid:** Planning a permission fix based on the PreToolUse hook `permissionDecision: "allow"` approach (Approach E). F15-T01 spike proved conclusively that the sensitive-file guard is a separate layer that runs independently of hook output — the hook returned `allow` and the file was still denied. Any future Architect who sees a `.claude/**` write-permission problem should skip directly to `--allowedTools` or path restructuring, not hook-based allow.

**Pattern to repeat:** When a permission gap surfaces in headless, before changing `--permission-mode` or restructuring paths, try passing `--allowedTools` with the required tools — it is the smallest blast radius fix and does not change project structure or downstream contracts. If `--allowedTools` is also insufficient, then escalate to path restructuring (Approach C) with an ADR documenting the downstream contract change.

## F16 — 2026-05-08
**What worked:** 10-AC feature with all ACs having machine-checkable validation commands (grep, python3 assertion, bash -n). Readiness gate caught the T08/T09 same-file collision before Wave 2 ran — separating into sequential waves eliminated the issue with zero rework.

**What to avoid:** New config blocks without synthetic fixture placeholders. When Wave 0 adds a config block, Wave 0 should also commit a synthetic test fixture for any Wave 3+ test that reads live-API output. Otherwise the test can only run with an API key — breaks structural CI.

**Pattern to repeat:** Wave 0 checklist addition: (1) every subprocess log goes to `<dest>/_pipeline/`, not `/tmp/`; (2) every key in a new config block has a `cfg.get(...)` in the consuming code; (3) if any Wave 3+ test reads output from a live-API call, Wave 0 commits a synthetic fixture validated against the schema.

## F17 — 2026-06-09
**What worked:** Sharded brief with named sections (00-overview through 05-smoke) and a task-by-task shard citation list kept each developer agent's context narrow and relevant. Clear dependency graph in the README made wave assignment unambiguous.

**What to avoid:** Writing an AC that says "all N variants represented" when the feature has a non-intervention constraint (e.g., "do not change agent behavior"). The live corpus may only produce a subset of variants, making the AC aspirationally unmet.

**Pattern to repeat:** When an AC says "all variants represented" and the feature has a non-intervention constraint, annotate it at planning time: "(synthetic fixture must cover remaining variants that the live corpus cannot produce)". This flags the intent without requiring live corpus coverage and prevents a re-review cycle at TechLead time.

## F27 — 2026-06-11
**What worked:** Thin alias-delegation pattern (marker line + delegates-to target + identical mirror in `.claude/commands/`) made structural ACs trivially testable with grep-based tests. Marker conventions (`<!-- bmad-new: persona=<...> phase=<...> -->`) for a generated-file family enable cheap structural tests across the whole family.
**What to avoid:** When a Wave-0 decision skips a planned task (here T03), other tasks/docs drafted independently can still describe the skipped behavior as shipped — grep docs for the skipped task's filenames/permissions before final review. Also: reference/planning images can land at repo root under a different filename than the brief uses and go untracked — place them under `docs/` with the brief's filename or gitignore explicitly.

## F34 — 2026-11-26
**What worked:** Separating data-path fixes (Wave 0) from business-logic wiring (Wave 1) prevented integration issues. Clean collision avoidance: T01 (watcher+caps), T02 (commands.rs), T03 (commands.rs chat area), T04 (watcher.rs tray), T05 (frontend TS) -- no shared files within any Wave.

**What to avoid:** When a task file describes a Tauri command that accepts a string parameter and passes it to `bash -c`, the architect MUST include a security note requiring mitigation (whitelist or confirmation gate). This was missed for `execute_action()` and caught only at TechLead review.

**Pattern to repeat:** For any task that creates diagrams, include `grep -q "F<NN>" docs/diagrams/INDEX.md` as a mandatory AC. This is the 6th time INDEX.md was missed. Add this to the architect's standard AC template for diagram tasks.

## F35 — 2026-11-26

**What worked:** Structuring waves so the bug fix (T01: promote directory fix) and refactor (T02: triage consolidation) are separate parallel tasks in Wave 0 prevented the refactor from blocking the fix and allowed immediate testing of corrected behavior. The dependency graph was clean: Wave 0 (fix + refactor + fixtures) → Wave 1 (E2E + live fire) → Wave 2 (docs + diagrams). No cross-wave surprises.

## F36 — 2026-11-27

**What worked:** The 4-scanner modular architecture (each scanner = one function, one data source, one status/findings output) makes the agent extensible without touching the aggregator. Wave 1 had 4 parallel scanner tasks with zero shared files — clean parallelism. Wave 0 included a lib stub so the CLI could be syntax-checked before scanners were implemented.

**What to avoid:** When planning a monitoring agent, include the report aggregator and E2E test in the same wave (Wave 2) rather than separating them. The aggregator is the only consumer of scanner output, so testing it separately from the E2E test adds no value.

**Pattern to repeat:** Scanner -> Aggregator -> Card pattern: each scanner reads one data source and sets status + findings variables. The aggregator computes worst status, writes report JSON, and creates War Room cards grouped by finding type with dedup. Future agents (Charlie, Delta) should follow this exact shape.

**What to avoid:** When a feature adds a new CLI command, mandate a single implementation location from Wave 0. F35 inherited a bug where promote logic was duplicated across 3 locations (CLI, triage inline, lib), each with divergent behavior. The Architect should mandate "single source of truth" as an explicit AC for any feature that creates or modifies a CLI entrypoint.

**Pattern to repeat:** When a feature is "fix + refactor + validate", structure as: Wave 0 = fix + refactor (parallel, no shared files) + test fixtures; Wave 1 = E2E test + live fire validation (depends on Wave 0); Wave 2 = docs, ADR, diagrams (depends on Wave 1 results for the live fire report content). This three-wave shape cleanly separates code change, validation, and documentation.

## F46-F59 — 2026-11-29 (Wave A-E bulk planning)

**What worked:** Grouping features by theme into Waves (A=hardening, B=tests, C=UX, D=integrations, E=presentation) maximized parallelism. All features within a Wave are independent — no cross-feature file conflicts. 4 architects ran in parallel for Wave A, producing 20 tasks in ~5 minutes. Combined architect+developer agents (plan AND implement in one shot) eliminated the round-trip for Waves B-E.

**Pattern to repeat:** For "squad agent" features (Bravo, Charlie, Delta, Echo), use the Scanner→Aggregator→Card pattern as a template. Each new agent is structurally identical: `lib/<name>-<role>.sh` with N scanner functions + `_scan_all` + report writer + card creator. CLI: `bin/didio-<name>.sh` with scan/report subcommands. Config: `blackhawk.squad.<name>.enabled`. Orchestrator: add to squad-orchestrator scan loop. This pattern scaled from 3 to 4 agents (Echo) with zero structural surprises.

**Pattern to repeat:** For integration features (Jira, Multi-LLM, External VM), plan as: Wave 0 = abstraction layer + config schema; Wave 1 = CLI commands + driver implementations; Wave 2 = mock server + E2E tests + diagrams. The `enabled: false` default + mock server pattern makes every integration testable without external dependencies.

**What to avoid:** When planning 4+ features in parallel, verify file overlap matrix before launch. F47 and F48 both touched `didio-warroom.sh` — worktree isolation resolved this, but if running without worktrees, these must be sequential. Document shared-file conflicts in the Wave planning table.
