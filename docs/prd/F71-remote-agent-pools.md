# PRD: F71 -- Remote Agent Pools (VM Fleet Management)

## Problem

F58 introduced single-VM execution via `lib/vm-manager.sh`, but allocation
uses simple round-robin. As fleet size grows, the system needs load
balancing, health monitoring, capacity tracking, and auto-scaling hints
to manage agent distribution efficiently.

## Solution

Extend the VM management layer with fleet-level intelligence:

1. **Capacity Tracking** -- Real-time visibility into total/used/available
   agent slots across all VMs.
2. **Health Monitoring** -- Per-VM health state (healthy/degraded/offline)
   based on last-seen timestamps and consecutive failure counts.
3. **Load Balancing** -- Least-loaded allocation replaces round-robin,
   picking the VM with the lowest running/max ratio.
4. **Balance Detection** -- Flag imbalanced distributions when one VM is
   heavily loaded while another sits idle.
5. **Auto-Scaling Recommendations** -- Suggest adding VMs when queue
   depth exceeds capacity, or removing VMs when utilization is very low.

## Architecture

- `lib/agent-pool.sh` -- Source-only library with 4 scanners, load
  balancer, report writer, and card creator. Follows the echo-communications
  pattern exactly.
- `bin/didio-pool.sh` -- CLI entry with scan/status/capacity/allocate.
- `didio.config.json` -- `vm.fleet` sub-block for fleet configuration.
- War Room integration -- Actionable findings create cards with
  `[AgentPool]` prefix for Black Hawk triage.

## Non-Goals

- Actual VM provisioning/destruction (future F-series)
- SSH health probing during scan (uses state files only)
- Agent migration between VMs (manual redistribution only)

## Success Criteria

- 12 E2E tests passing in TAP format
- Scanners produce correct findings for each scenario
- Load balancer picks least-loaded VM
- Configuration documented and integrated
