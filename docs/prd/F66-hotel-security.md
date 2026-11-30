# PRD: F66 -- Hotel Agent (Advanced Security)

## Summary

Hotel is the eighth NATO phonetic squad member for the Black Hawk framework.
It provides deep application security scanning beyond Delta's scope: OWASP
Top 10 pattern detection, dependency vulnerability analysis, security posture
scoring, and automated remediation recommendations.

## Problem

Delta handles basic security hygiene (secrets, dangerous shell patterns,
guardrail compliance, permission checks). However, the framework lacks
deep application security analysis: OWASP vulnerability patterns in code,
dependency CVE detection, aggregate security posture scoring, and actionable
remediation suggestions.

## Solution

Add Hotel as a source-only library (`lib/hotel-security.sh`) with 4 scanners:

1. **OWASP Top 10 Scanner** -- Pattern-match code files for injection, broken
   auth, sensitive data exposure, broken access control, security misconfig,
   XSS, known vulnerable components, and insufficient logging.

2. **Dependency Vulnerability Scanner** -- Scan package manifests and lock
   files for known vulnerable package patterns, outdated major versions,
   unpinned dependencies, and dev dependencies in production.

3. **Security Posture Scanner** -- Aggregate Delta findings + Hotel findings
   into a weighted score (0-100). Track posture over time.

4. **Remediation Engine** -- Generate specific fix suggestions with code
   examples, config changes, and priority levels.

## CLI

- `didio hotel scan` -- Run all 4 scanners
- `didio hotel owasp` -- Generate human-readable OWASP report
- `didio hotel posture` -- Generate security posture report
- Options: `--dry-run`, `--continuous`, `--once`, `--json`

## Integration

- Registered in `didio.config.json` under `meta_agents.blackhawk_hotel`
- Integrated into Squad Orchestrator with cross-scanner correlations
- War Room cards for actionable findings
- JSON reports in `logs/agents/hotel-report-*.json`

## Success Criteria

- 12 E2E tests passing
- OWASP scanner detects injection and XSS patterns
- Dependency scanner handles missing package files gracefully
- Posture score computes correctly (0-100)
- Remediation engine generates suggestions for each finding
- Squad Orchestrator includes Hotel in coordinated scans
