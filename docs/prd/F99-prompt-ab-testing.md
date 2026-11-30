# PRD: F99 — Prompt A/B Testing

## Overview
Extends self-tuning (F86) with ability to run two prompt variants for the same role across consecutive pipeline runs and compare outcomes statistically. Trial mode alternates variants, then produces comparison report.

## Deliverables
1. **`lib/prompt-experiment.sh`** — Core: `experiment_create <role> <variant_b_path>` (register), `experiment_select <role>` (returns which variant for this run), `experiment_record <role> <outcome_json>` (record result), `experiment_report <experiment_id>` (comparison), `experiment_conclude <experiment_id>` (pick winner, archive)
2. **`bin/didio-experiment.sh`** — CLI: `didio experiment create <role> <variant>`, `didio experiment status`, `didio experiment report <id>`, `didio experiment conclude <id>`
3. Storage: `logs/experiments/` (experiment state files, run results)
4. Comparison metrics: success rate, duration, quality scores (if QA data available)
5. Config: `experiments` block (enabled, min_runs_per_variant, default_trial_size, auto_conclude)
6. Tests: 12 TAP tests
7. Diagrams + README update
