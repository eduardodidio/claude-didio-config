# Leadership Forum -- Live Demo Script v3

**Duration:** ~15 minutes
**Prerequisites:** Terminal open in the claude-didio-config project root, Python 3 available

---

## Step 1: Show the Framework (30s)

```bash
# Show project structure
ls CLAUDE.md README.md docs/ tasks/ agents/ memory/

# Show agent learnings (12+ roles, 700+ lines)
wc -l memory/agent-learnings/*.md

# Show the config
cat didio.config.json | python3 -m json.tool | head -40
```

**Talking point:** "This is what a didio-managed project looks like. 12+ agent roles have accumulated 700+ lines of learnings across 62 features. The agents literally improve with every feature shipped."

---

## Step 2: War Room -- Add a Card (30s)

```bash
# Add a card to the War Room
didio warroom add "Refactor auth module for SSO support" \
  --body "Session handling needs rework for SAML integration" \
  --priority high \
  --tags "auth,refactor,sso"

# Show the card
didio warroom list
```

**Talking point:** "Anyone can add a card -- operator, agent, Jira sync, Slack, or any external system. Cards sit in the War Room until Black Hawk Alpha triages them."

---

## Step 3: Autonomous Triage -- Dry Run (45s)

```bash
# Show what autonomous triage would do
didio blackhawk auto --dry-run --once

# Show confidence threshold
python3 -c "import json; c=json.load(open('didio.config.json')); print(f'Confidence threshold: {c[\"blackhawk\"][\"auto_confidence_threshold\"]}')"
```

**Talking point:** "Alpha reads all ADRs, learnings, and existing features before making a recommendation. Cards above 0.8 confidence are auto-promoted. Below that, an alert is raised. The dry-run shows what would happen without consuming tokens."

---

## Step 4: Live Board in Browser (45s)

```bash
# Start the live board
didio board &

# Navigate to http://localhost:8844
```

**Talking point:** "Zero dependencies -- Python stdlib HTTP server plus a single HTML file. Two views: War Room for triage, Standard Board for execution. Drag-and-drop to move cards. Command Center shows alerts with confidence bars."

**Show:** Toggle War Room / Standard Board. Drag a card. Dark/light mode toggle.

---

## Step 5: Squad Scan with Correlation (45s)

```bash
# Run all scanners
didio squad scan

# Show squad report with cross-scanner correlation
ls logs/agents/squad-report-*.json
cat logs/agents/squad-report-*.json | python3 -m json.tool | head -40
```

**Talking point:** "11 specialized agents scan in parallel. Bravo checks CI/CD, Charlie monitors framework health, Delta scans for secrets, Hotel checks OWASP vulnerabilities. The squad report correlates findings across all agents."

---

## Step 6: India Analytics Report (45s)

```bash
# Run India analytics agent
didio agent india analyze

# Show trend detection
didio agent india trends --last 30
```

**Talking point:** "India tracks velocity, defect rates, and patterns over time. It detects when a team is slowing down before the team notices, and identifies which types of features tend to introduce the most bugs."

---

## Step 7: Juliet Quality Analysis (45s)

```bash
# Run Juliet quality check
didio agent juliet scan

# Show test gap analysis
didio agent juliet gaps
```

**Talking point:** "Juliet identifies test gaps, code coverage holes, and quality regressions. It recommends exactly which tests to write to maximize quality improvement with minimal effort."

---

## Step 8: Kilo Documentation Generation (45s)

```bash
# Run Kilo doc generation
didio agent kilo generate

# Show what was generated/updated
didio agent kilo status
```

**Talking point:** "Kilo automatically generates and maintains documentation. It detects when docs drift from code, generates missing ADRs, updates diagrams, and keeps README current. Documentation is never stale."

---

## Step 9: TUI Interaction (60s)

```bash
# Launch the interactive TUI
didio tui
```

**Talking point:** "Full terminal UI for agent management. Real-time agent status, log streaming, board interaction, and approvals -- all from the keyboard. No browser needed."

**Show:** Navigate between panels. View agent logs. Approve a pending item.

---

## Step 10: Plugin Installation (45s)

```bash
# Browse marketplace
didio marketplace search "code review"

# Install a plugin
didio plugin install example-scanner

# List installed plugins
didio plugin list
```

**Talking point:** "The Plugin SDK lets anyone build specialized agents. The Marketplace is where teams share them. Install, configure, and run -- just like npm for AI agents."

---

## Step 11: Audit Trail Inspection (30s)

```bash
# Show recent audit entries
didio audit log --last 20

# Show audit for a specific feature
didio audit log --feature F87
```

**Talking point:** "Every agent action is logged in an immutable audit trail. Who did what, when, and why. Full traceability for compliance and debugging."

---

## Step 12: RBAC Role Switching (30s)

```bash
# Show current roles
didio rbac roles

# Show permissions for 'operator' role
didio rbac show operator

# Show what a 'viewer' can do (read-only)
didio rbac show viewer
```

**Talking point:** "Four roles: admin, operator, viewer, agent. Each has different permissions. Agents can only perform their designated actions. Viewers can observe but not modify."

---

## Step 13: SLA Monitor Dashboard (30s)

```bash
# Show SLA status
didio sla status

# Show metrics
didio sla metrics --last 7d
```

**Talking point:** "SLA monitoring tracks response times, throughput, and agent availability. Alerts fire when SLAs are at risk, before they're breached."

---

## Step 14: Predictive Scheduler (45s)

```bash
# Show workload forecast
didio schedule forecast

# Show predicted completion times
didio schedule estimate F89 F90 F91
```

**Talking point:** "The predictive scheduler analyzes historical data to forecast workload and estimate completion times. It pre-allocates resources before demand spikes. No more surprise crunches."

---

## Step 15: DOB Benchmark Comparison (60s)

```bash
# Run DOB benchmark on current state
didio dob run --latest

# Compare with baseline
didio dob compare baseline latest

# Show multi-feature trends
didio dob trend --features F80 F81 F82 F83 F84 F85 F86 F87
```

**Talking point:** "The DOB benchmark measures quality across 12 dimensions. We track trends over time and compare across features. This is how we prove the framework improves quality, not just speed."

**Show:** Radar chart of DOB dimensions. Trend line showing improvement over features.

---

## Closing (30s)

**Talking point:** "62 features, 650+ tests, 11 specialized agents, enterprise governance, plugin ecosystem, and self-optimizing intelligence. This is what AI-assisted development looks like when it's done right. Questions?"
