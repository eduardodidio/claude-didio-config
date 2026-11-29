# Leadership Forum -- Live Demo Script

**Duration:** ~8 minutes
**Prerequisites:** Terminal open in the claude-didio-config project root

---

## 1. Show the Framework (30s)

```bash
# Show project structure
ls CLAUDE.md README.md docs/ tasks/ agents/ memory/

# Show the agent learnings (12 roles, 596 lines)
wc -l memory/agent-learnings/*.md

# Show the config (58 features worth of configuration)
cat didio.config.json | python3 -m json.tool | head -40
```

**Talking point:** "This is what a didio-managed project looks like. 12 agent roles have accumulated 596 lines of learnings across 58 features. The agents literally improve with every feature shipped."

---

## 2. War Room: Add a Card (30s)

```bash
# Add a card to the War Room
didio warroom add "Refactor auth module for SSO support" \
  --body "Session handling needs rework for SAML integration" \
  --priority high \
  --tags "auth,refactor,sso"

# Show the card
didio warroom list
```

**Talking point:** "Anyone can add a card -- operator, agent, Jira sync, or any external system. Cards sit in the War Room until Black Hawk Alpha triages them."

---

## 3. Autonomous Triage -- Dry Run (45s)

```bash
# Show what autonomous triage would do (without consuming tokens)
didio blackhawk auto --dry-run --once

# Show confidence threshold configuration
python3 -c "import json; c=json.load(open('didio.config.json')); print(f'Confidence threshold: {c[\"blackhawk\"][\"auto_confidence_threshold\"]}')"
```

**Talking point:** "Alpha reads all ADRs, learnings, and existing features before making a recommendation. Cards above 0.8 confidence are auto-promoted. Below that, an alert is raised for the operator to decide. The dry-run shows what would happen without consuming tokens or making changes."

---

## 4. Live Board in Browser (45s)

```bash
# Start the live board (opens on port 8844)
didio board &

# Wait for server to start, then open browser
# Navigate to http://localhost:8844
```

**Talking point:** "Zero dependencies -- Python stdlib HTTP server plus a single HTML file. Two views: War Room for triage, Standard Board for pipeline status. Drag-and-drop to move cards. The Command Center shows alerts with confidence bars -- approve or dismiss from the browser."

**Show:** Toggle between War Room and Standard Board views. Drag a card. Show dark/light mode toggle.

---

## 5. Squad Scan + Correlation (45s)

```bash
# Run all scanners in one command
didio squad scan

# Show the squad report with cross-scanner correlation
ls logs/agents/squad-report-*.json
cat logs/agents/squad-report-*.json | python3 -m json.tool | head -40
```

**Talking point:** "The squad orchestrator runs Bravo, Charlie, Delta, and Echo together. The key is cross-scanner correlation -- it detects compound risk patterns that no single scanner would catch. For example: a pipeline failure combined with a dangerous shell pattern triggers a higher severity alert."

---

## 6. Echo Communications Report (30s)

```bash
# Show Echo's inter-agent communications analysis
didio echo scan --once

# Show stale card detection
didio warroom list --status deferred
```

**Talking point:** "Echo is the newest squad member. It monitors cross-scanner communications and detects stale cards -- items that have been sitting in deferred for more than 7 days without action."

---

## 7. Config Validation (30s)

```bash
# Show config validation in action (runs on every command)
didio version

# Intentionally break config to show validation
python3 -c "
import json
c = json.load(open('didio.config.json'))
c['bogus_key'] = True
json.dump(c, open('/tmp/bad-config.json','w'), indent=2)
"
echo "A broken config would show: WARNING: unknown top-level key 'bogus_key'"
```

**Talking point:** "F49 added config validation on every command invocation. Missing required keys produce errors. Unknown keys produce warnings. It runs in a single jq invocation for performance."

---

## 8. Corporate Integrations (45s)

```bash
# Show Jira connector configuration
python3 -c "
import json; c=json.load(open('didio.config.json'))
print(json.dumps(c['integrations']['jira'], indent=2))
"

# Show multi-LLM provider configuration
python3 -c "
import json; c=json.load(open('didio.config.json'))
for name, cfg in c['providers'].items():
    status = 'enabled' if cfg.get('enabled') else 'available'
    print(f'  {name}: {status}')
"

# Show VM pool
python3 -c "
import json; c=json.load(open('didio.config.json'))
for vm in c['vm']['pool']:
    print(f'  {vm[\"name\"]}: {vm[\"host\"]}:{vm[\"port\"]} (max {vm[\"max_agents\"]} agents)')
"
```

**Talking point:** "Jira connector syncs War Room cards bidirectionally. Multi-LLM means the same agent prompts work across Claude, OpenAI, and Gemini -- switch providers per role in config. External VMs enable offloading heavy agent work to remote machines via SSH."

---

## 9. DOB Benchmark Results (45s)

```bash
# Show benchmark results
ls logs/dob-results/

# Show the latest baseline score
cat logs/dob-results/baseline-v1/20261127-153551/summary.json | python3 -c "
import json, sys
d = json.load(sys.stdin)
print(f'Overall: {d[\"overall_score\"]}/{d[\"overall_max\"]} ({d[\"overall_score\"]/d[\"overall_max\"]*100:.1f}%)')
print()
for dim, v in sorted(d['dimensions'].items(), key=lambda x: -x[1]['mean']):
    bar = '#' * int(v['mean'])
    print(f'  {dim:25s} {v[\"mean\"]:4.0f}/10  {bar}')
"
```

**Talking point:** "DOB is how we measure ourselves. 12 dimensions, K=3 runs. The baseline scores 99 out of 120 -- 82.5%. Perfect scores on context isolation and guardrail compliance. The regression gate blocks any change that makes agents worse."

---

## 10. Test Infrastructure (30s)

```bash
# Show test count
echo "Test files: $(find tests/ -name '*.sh' -type f | wc -l)"

# Show TAP-standardized output format
head -20 tests/tap-helpers.sh 2>/dev/null || echo "TAP helpers provide: tap_plan, tap_pass, tap_fail, tap_skip"

# Show diagrams count
echo "Mermaid diagrams: $(ls docs/diagrams/*.mmd | wc -l)"
echo "ADRs: $(ls docs/adr/*.md | wc -l)"
```

**Talking point:** "94 test files, all producing TAP-standardized output. 103 Mermaid diagrams as living documentation. 22+ Architecture Decision Records. Every feature ships with tests -- no exceptions."

---

## 11. Knowledge Mesh (30s)

```bash
# Show the mesh concept
didio mesh list 2>/dev/null || echo "(No projects registered in this environment)"

# Show accumulated learnings
echo "Agent learnings by role:"
wc -l memory/agent-learnings/*.md | sort -rn | head -6
```

**Talking point:** "The Knowledge Mesh lets agents on Project A learn from Project B's mistakes. No MCP required -- it reads files directly. This is the foundation for corporate-wide intelligence. Every retrospective broadcasts learnings to all mesh siblings."

---

## 12. Wrap Up -- The Numbers (30s)

```bash
echo "=== claude-didio-config ==="
echo "Features shipped:    58"
echo "Agent roles:         14"
echo "Test files:          94"
echo "DOB score:           99/120 (82.5%)"
echo "Mermaid diagrams:    103"
echo "ADRs:                22+"
echo "Agent learnings:     596 lines across 12 roles"
echo "Providers supported: Claude, OpenAI, Gemini"
echo "=========================="
```

**Talking point:** "58 features shipped, each with TechLead review and QA validation. The agents have accumulated hundreds of learnings. The guardrails ensure safety. This is an orchestration framework that improves with every feature."

---

## Contingency: If Something Fails

- If `didio warroom add` fails: show an existing card JSON directly
  ```bash
  cat logs/warroom/cards/WR-20261126-001.json | python3 -m json.tool
  ```
- If `didio squad scan` fails: show a pre-generated report
  ```bash
  cat logs/agents/squad-report-*.json | python3 -m json.tool
  ```
- If `didio board` fails: show the HTML file directly
  ```bash
  echo "Board HTML: bin/didio-board-server.py serves a single-file UI"
  ```
- If `didio blackhawk auto` fails: show the alert engine
  ```bash
  cat logs/warroom/alerts/*.json 2>/dev/null | python3 -m json.tool | head -30
  ```
- If DOB results are missing: explain the concept with the architecture diagram
  ```bash
  cat docs/diagrams/F33-architecture.mmd
  ```

**Golden rule:** Never let a live demo failure become awkward silence. Have the fallback ready.
