# Anti-Pattern Index

Generated: 2026-12-02T13:26:52Z

Total patterns detected: 6

## BLOCKING Patterns (2+ recurrences)

| Pattern | Occurrences | First Seen | Files |
|---------|-------------|------------|-------|
| AC checkbox integrity — unchecked or false-positive checkboxes in task files | 12 | F03 | developer.md, qa.md, techlead.md |
| INDEX.md staleness — missing entries when diagrams are created | 11 | F05 | architect.md, developer.md, qa.md, techlead.md |
| Task marked done but primary file artifact missing/absent | 10 | F02 | developer.md, qa.md, techlead.md |
| Test/smoke script created but never executed before marking done | 7 | F06 | developer.md, qa.md, techlead.md |
| CLI dispatcher delegates to stale global binary instead of local script | 2 | F15 | developer.md, techlead.md |
| Repeated issue with `docs/diagrams/INDEX.md` in avoid sections | 2 | F05 | developer.md, techlead.md |

## Detection Methods

- **recurrence-keyword**: Lines containing words like 'recurred', 'again', 'consecutive'
- **cross-file**: Same anti-pattern detected across multiple roles/features
- **repeated-file**: Same file mentioned in 'What to avoid' across 2+ features

## Stats

- Learnings files scanned: 12
- Feature sections analyzed: 73
- Anti-patterns detected: 6
