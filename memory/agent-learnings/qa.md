# QA Agent Learnings

## F02 — 2026-04-15

**What worked:** Tech Lead review flagged a missing test scenario and a canonical registry violation before QA ran — reading the review file first saved redundant discovery work.

**What to avoid:** Do not skip diffing the implemented test file against the task's "Test scenarios" section. Each listed scenario is a required test; if it's missing, create it — do not just report it. Also check canonical registry modules (e.g., `statusStyles.ts`) for functions that hardcode literal strings that should delegate to the registry map.

**Pattern to repeat:** Spy-based memo stability test: `vi.mock('@/lib/selectors', async (importOriginal) => { const actual = await importOriginal(); spy.mockImplementation(actual.fn); return { ...actual, fn: spy }; })` — then assert `spy.mock.calls.length` is stable after `rerender()` with same data reference. Clean, low-overhead useMemo correctness proof with no React Profiler boilerplate.

## F05 — 2026-04-14

**What worked:** For infra/operational features with no automated test suite, all 4 acceptance criteria were met by reviewing the evidence documentation in the README. Diagram accuracy was cross-checked against the actual sync scripts. Tech Lead follow-up items were triaged: INDEX.md gap (missing F04 entries) was fixed directly by QA; `didio.config.json` cosmetic change was verified as intentional.

**What to avoid:** Assuming INDEX.md is up to date when a feature creates diagrams. Carry-over gaps from prior features (F04 entries were never added) are in scope for QA to fix — a missing index entry is the same class of issue as an unchecked acceptance criterion.

**Pattern to repeat:** When the Tech Lead returns APPROVED_WITH_FOLLOWUP, triage each follow-up item: fix correctness and documentation-completeness issues (INDEX.md, diagram accuracy) directly during QA; defer commit/staging operations to the next commit wave; verify "intentional change" claims by reading the actual diff. Always check `docs/diagrams/INDEX.md` has entries for every `.mmd` file referenced in the feature task.

## F03 — 2026-04-14

**What worked:** Reading the Tech Lead review before running tests surfaced actionable follow-up items (stderr logging, diagram label fixes) that QA could fix directly rather than just report. This is the right division of labour: QA fixes what is clearly wrong; reports what is genuinely debatable.

**What to avoid:** Trusting that cross-stack acceptance criteria (e.g., `npm run test` inside a Python/bash feature) were run by the developer. Explicitly run and record every global criterion — especially ones that require tools outside the feature's primary stack.

**Pattern to repeat:** When a Tech Lead review returns APPROVED_WITH_FOLLOWUP, triage the follow-up items: fix code/diagram correctness issues directly during QA pass, record documentation-hygiene items in the QA report but don't block the verdict on them. Always re-run the full test suite after applying QA fixes to confirm nothing regressed. Check diagram labels against the actual implementation (not just the spec) — subtle vocabulary mismatches ("hash" vs "string compare") erode trust in documentation over time.

## F06 — 2026-04-18

**What worked:** Bulk-ticking AC boxes via inline `python3` with an audit-trail note (`_(QA: ticked after <evidence>)_`) under each `## Acceptance criteria` header — gives reviewers a months-from-now answer to "why is this checked". Re-running both `F06-integration-test.sh` (19/19) and `F06-token-benchmark.sh` (82%) before writing the QA report grounded the verdict in fresh evidence rather than developer self-reporting.

**What to avoid:** Marking partial outcomes with full `[x]` for the sake of a green-looking task file. T03 had 7/9 migration entries succeed; honest status is `[~] partial 7/9` plus a `[ ]` on the un-verified idempotent re-run. Honesty > optimism — the TechLead review is the source of truth, the task file just mirrors it.

**Pattern to repeat:** Dual-write retrospective (passo 3 local-append + passo 3b `memory_add` mirror) closes the loop on any feature that introduces a new memory-store path — the feature validates itself by being the first user of its own pattern. Always include a provenance-prefix line (`Mirrored from memory/agent-learnings/<role>.md@<feature>`) on `memory_add` content to lower sandbox `Content Integrity` denial risk.

## F09 — 2026-04-25

**What worked:** Cross-checking the machine-readable decision line (`## Decision` in scan-exclusion doc) against the actual implementation caught a doc/code mismatch that would have caused the scan exclusion test to select the wrong branch and fail.  Running `git status` on `bin/` and `templates/bin/` together found a dangling-symlink risk that the TechLead missed.

**What to avoid:** Trusting that TechLead APPROVED means all declared artifacts exist. F09 T03 was APPROVED but `tests/F09-scan-exclusion.sh` was never created. Pattern: for every task the TechLead reviewed, `ls`/`grep` each declared output file before accepting the verdict. TechLead reviews describe intent; QA verifies existence.

**Pattern to repeat:** For features that add new `bin/` scripts with `templates/bin/` symlinks — check both `git status bin/<script>` AND `git status templates/bin/<script>`. A staged symlink pointing to an untracked target is a dangling symlink on any fresh clone. This is a class of BLOCKING issue that doesn't show up in a code review unless you explicitly check `git status` for the target file.

## F07 — 2026-04-20

**What worked:** Stubbing `didio-spawn-agent.sh` via `DIDIO_SPAWN_CMD` env override let the e2e test drive the full pause → schedule → resume cycle without spending a single real token. 13 scenarios in < 15s including SIGTERM of real sleep-loop PIDs. Fake meta files + seeded state.json exercise the real pause.sh code path, not a mock.

**What to avoid:** Tests that seed "poisoned" fixtures (e.g. `session-budget.json` with `pct=0.99`) WITHOUT an `EXIT` trap from line 1. We bricked the host session twice during development because the smoke test's fixtures survived to the next tool call. `trap _cleanup EXIT` with a full fixture enumeration + state.json backup/restore is non-negotiable for tests that write to paths consumed by live hooks.

**Pattern to repeat:** `LC_ALL=C grep -aq` for asserting against outputs containing embedded NUL bytes (e.g. anything built from `printf '%s\0' "$@"`). Default grep in UTF-8 locale silently fails to match multi-byte patterns across nul-terminated lines. `-a` forces text mode, `LC_ALL=C` treats bytes as bytes.

**Pattern to repeat:** Portable backdating — `python3 -c "import os; os.utime('$f', ($t-600,$t-600))"` works on every platform. Never use `touch -t` for staleness tests — the format mixes local and UTC in confusing ways.

## F10 — 2026-04-26
**What worked:** Reading the TechLead review first (APPROVED_WITH_FOLLOWUP with explicit IMPORTANT/MINOR classification) made QA triage fast — IMPORTANT items get fixed, MINOR items get fixed, IMPORTANT gaps (like AC7 no test) got a new test created immediately. The QA prior-learning "create the test, don't just report it" was correctly applied: the AC7 bypass test was written and passed 9/9.

**What to avoid:** Accepting "verified via documentation text" as evidence for AC7-class features. Any env-var bypass or safety gate must have an automated structural test that asserts the token exists in every expected file — even if the behavior is a Claude slash command and can't be exercised by shell. Documentation can drift; a test catches the drift.

**Pattern to repeat:** When an AC's artifact is supposed to land at a specific path (e.g., `tasks/features/F09-*/readiness-report.md`) always `ls`/`find` that path before accepting the TechLead verdict. TechLead reviews describe intent; QA verifies existence. If the file is at a different location (e.g., in `tests/F10-fixtures/`), copy it to the declared path — the spec is authoritative.

## F11 — 2026-04-26
**What worked:** Reading both TechLead reviews (REJECTED → APPROVED_WITH_FOLLOWUP) up front reduced discovery work — the two IMPORTANT issues were clearly documented with exact file/line references. Fixing issues in-place (harden `_warn`, move option block, correct false-positive AC boxes) rather than just reporting them kept the feature moving.

**What to avoid:** False-positive AC checkboxes are a new class of integrity failure harder to catch than empty boxes. The checkbox looks complete but the condition is false. Pattern to detect: for any AC that cites a grep command as evidence, run the command and compare the output to what the checkbox claims.

**Pattern to repeat:** When a `_warn` in a test script is confirmed stale (the referenced task is done), harden it to `_fail` immediately during QA — don't defer. The swap from 1 soft-warn to 2 hard-fail assertions added 1 net assertion (31 vs 30) and made the suite a true regression gate. This is the correct end-state for any `_warn` whose trigger condition has been resolved.

## F12 — 2026-04-27

**What worked:** All three smokes (9/15/9 = 33 checks) re-run before writing the QA report grounded the verdict in fresh evidence. Triaging the three TechLead follow-up items and fixing them directly (status field, stale comment, missing Notes section) rather than just documenting them kept the feature clean without blocking the verdict.

**What to avoid:** Marking end-to-end behavioral validation as complete when only structural/DRY_RUN evidence exists. For Tier 2 features (wave summaries, sharding), structural-only is sufficient per the task spec — but the QA report must explicitly say "structural-only, end-to-end deferred" rather than silently omitting the qualification.

**Pattern to repeat:** For every AC that has a kill-switch (enabled=false, threshold=9999), the smoke must test both the ON path and the OFF path. A smoke that only tests the happy path is not a kill-switch test — it is a regression test for the feature being on. The OFF path is the one that prevents future accidental activation in downstream projects.

## F13 — 2026-04-27

**What worked:** Using `DIDIO_DRY_RUN=1` on `F13-tea-e2e.sh` validated spawn configuration (model/fallback/effort flags) and gate logic (scenarios C/C2) without a live Claude API call — covering 2 of 4 scenarios structurally. F13-sync-smoke.sh ran to exit 0, confirming AC7 per-project preservation. Reading both TechLead reviews before starting QA gave a complete picture of what was fixed vs what remained scaffold-only.

**What to avoid:** Treating e2e scenarios that require live API as "PASS" based on dry-run alone. The correct QA disposition: mark them `scaffold-only` explicitly in the report, note the scenario labels and what they would verify, and do not inflate the verdict. The distinction matters when a future QA re-runs the feature.

**Pattern to repeat:** For features with live-API-dependent e2e tests, always run the non-live scenarios (gate logic, config reads, bypass flag) first — they give structural confidence and complete AC coverage for the opt-out paths. Document live scenarios as scaffold with a one-line description of what they verify when run with real API.

## F15 — 2026-04-27
**What worked:** Reading all TechLead reviews (third review resolved prior REJECTED) up front gave a complete picture of what changed per cycle. Running all unit tests fresh (F15-exit-override: 14/14, F15-pre-tool-unit: 17/17, F09-archive: 39/39, F15-sync-regression: PASS) grounded the verdict in current evidence. The ADR Approach C inconsistency (described as "rejected" but implemented in T08) was caught by cross-referencing the decision/ADR against task notes — this class of doc/code mismatch is easy to miss in TechLead reviews that focus on code correctness.

**What to avoid:** Treating a TechLead MINOR item about INDEX.md as "documentation only" without fixing it during QA. INDEX.md drift is a first-class correctness issue when it misrepresents the implemented allow path — future developers and architects will be misled. Fix MINOR index items during QA pass.

**Pattern to repeat:** For features where the implemented approach deviated from the ADR's Alternatives "rejected" list (e.g., an approach was deferred until a later wave), verify the ADR's Alternatives section accurately calls it "deferred" not "rejected". A "rejected" label on an implemented approach is an integrity failure that erodes trust in the decision record.

## F16 — 2026-05-08
**What worked:** AC validation commands as first-class deliverables (grep/python3/bash-n per AC) made the QA pass a scripted checklist rather than judgment calls. Reading the TechLead's two IMPORTANT items up front focused effort: fix `/tmp/poc-dev.log` + hardcoded timeouts directly in QA pass. Synthetic fixture committed for T09 unblocked `F16_FAST=1` CI run without an API key.

**What to avoid:** Accepting "fixture will be generated by T08" without checking if it was actually committed. T08 requires a live API; the fixture was never in the repo. Pattern: always `ls tests/fixtures/<FXX>-*` before running integration tests — if the fixture is missing, create a synthetic one validated against the schema.

**Pattern to repeat:** For code-generation features, check generated JSX/TSX for React correctness (not just syntax). `Math.random()` keys and similar patterns are silent bugs — they won't fail a build check but degrade runtime behavior. Include a targeted grep for known antipatterns (`Math.random`, `any` type, inline styles) as part of QA checklist for codegen features.

## F24 — 2026-05-13

**What worked:** Reading the tech-lead review files first (before inspecting code) immediately surfaced the BLOCKING DIDIO_CI doc error; reading `review-20260514T001652Z.md` (the follow-up) revealed it was still unresolved, focusing QA effort precisely.

**What to avoid:** Relying solely on the `--help` snippet drift test to catch prose/binary divergence. The snippet test guards the inline fenced block but not the surrounding paragraphs or the env var table rows that describe the same behavior.

**Pattern to repeat:** For each env var that appears in both a prose bullet and a table row, add a grep assertion that the table row description matches the binary's actual semantics — one `grep -qE '^\| \`VAR_NAME\`.*expected-value'` per var. Low cost, prevents silent behavioral misdescription that could break CI pipelines.

## F25 — 2026-06-06

**What worked:** Reading TechLead `## Retrospective Seeds` section before starting inspection eliminated re-discovery work — each seed had an exact role assignment and root cause. B1/B2 fixes were verified in under 2 minutes by reading the files directly.

**What to avoid:** Assuming "AC5 = upstream committed" is satisfied if only downstream commits are verified. F25 had all 7 downstream committed but the upstream (claude-didio-config) T01/T02/T03 changes were unstaged. Pattern: always run `git status` on the framework root repo and check for modified/untracked files in scope before writing the QA report.

**Pattern to repeat:** When the TechLead flags a missing test harness as IMPORTANT, create it during QA (don't just report it). `bin/tests/F25-unit.sh` was created by QA with 28 assertions covering all AC-relevant checks — this is the correct disposition. A test harness listed in the test plan is a required deliverable.

## F26 — 2026-06-07
**What worked:** Re-running a "claimed now N/N passing" test suite *inside the QA agent's own session* (not a clean shell) caught a real bug the ratification's own verification missed: `test-hook.sh` reported 14/14 only when `DIDIO_FEATURE` was unset, but every spawned agent session exports `DIDIO_FEATURE=<real-feature>`, which leaked into the suite's sandbox (built around a synthetic `F90-foo` fixture identity) and caused 4/10 false failures (`T1/T5/T6/T7:drop-count expected [1] got [0]`).

**What to avoid:** Trusting a "suite now passes N/N" claim verified only in a context (clean shell / no `DIDIO_*` exported) that differs from the suite's actual real-world caller (an agent session with `DIDIO_FEATURE`/`DIDIO_RUN_ID`/etc. always set). The number can be true and still misleading.

**Pattern to repeat:** For any test harness that builds a sandbox around a *synthetic* fixture identity (feature ID, project name, run ID), explicitly override every env var the code-under-test reads to resolve that identity (e.g. `DIDIO_FEATURE=""` in the invocation prefix) — don't assume `set -u` / sandboxed `$PROJ` paths are enough; inherited env vars bypass both. Verify by re-running the suite with the real session's env vars still set, not unset.

## F34 — 2026-11-26
**What worked:** Running `cargo check` and `npm run test` as independent parallel checks caught no issues and confirmed both stacks compile cleanly. Reading the TechLead review before starting QA gave a complete picture: 1 BLOCKING (INDEX.md), 1 IMPORTANT (command injection), 1 IMPORTANT (AC checkboxes), 3 MINOR. B01 was fixed directly during QA.

**What to avoid:** When `cargo` is not on the default shell PATH (common on Windows/MINGW), explicitly add `$HOME/.cargo/bin` to PATH before running `cargo check`. The integration test script assumes `cargo` is on PATH -- this will fail in environments where it isn't.

**Pattern to repeat:** For Tauri desktop app features, validate both Rust compilation (cargo check) and frontend tests (npm run test) independently. Structural grep checks in the integration test script serve as a fast wiring verification layer. Always fix BLOCKING TechLead items (like INDEX.md staleness) during QA rather than deferring.

## F35 — 2026-11-26

**What worked:** Live fire validation with real data (6 War Room cards through the full lifecycle) was more valuable than synthetic-only testing. The exercise uncovered the dry-run status issue (cards left in "triaging" after `--dry-run`) that unit tests alone would not have caught. Running E2E tests (19/19 TAP) before writing the QA report grounded the verdict in fresh evidence.

## F36 — 2026-11-27

**What worked:** Running the Bravo scanner against real project data (smoke test) validated detections that synthetic fixtures cannot: F33/F34 as real failed pipelines, stale token budget from actual usage. Combining synthetic E2E (18/18) + real smoke test gives higher confidence than either alone. Running F35 regression tests (19/19) confirmed no cross-feature impact.

**What to avoid:** `ls ... | wc -l` piping on MINGW/Windows returns inconsistent results when the glob matches zero files. Use bash array expansion `files=("$dir"/*.json); [[ -e "${files[0]}" ]]` for portable file counting in test scripts.

**Pattern to repeat:** For monitoring/intelligence agents, QA should validate against real project data in addition to synthetic fixtures. The real data catches detection accuracy issues (are the thresholds right? are the JSON paths correct?) that synthetic-only testing misses.

**What to avoid:** When a feature has a known limitation (agent spawn exit 126 in nested context), document the workaround as a first-class test path rather than silently skipping. F35 correctly used manual assessment injection as the documented fallback, and the live fire report captures both the limitation and the workaround.

**Pattern to repeat:** For features that fix a data-format bug (promote creating loose file vs directory), validate BOTH the corrected output format AND the error paths (no assessment, wrong recommendation, missing card) in the E2E test. The error paths are where the original bug would have silently produced wrong output — they need the most coverage.
