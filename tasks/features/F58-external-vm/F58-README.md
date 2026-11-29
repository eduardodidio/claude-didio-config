# F58 — External VM Resource Management

## Goal

Provide an SSH-based abstraction layer for offloading pipeline agent execution
to external VMs (cloud instances, on-prem servers). The implementation is fully
testable with a localhost loopback transport and dormant (no-op) when disabled.

## Architecture Impact

- **New lib**: `lib/vm-manager.sh` — VM pool abstraction (list, check, exec, copy, allocate)
- **New lib**: `lib/vm-executor.sh` — Pipeline execution on remote VMs (agent spawn, sync, collect)
- **New CLI**: `bin/didio-vm.sh` — `didio vm` subcommand tree
- **Config**: `didio.config.json` gains a `vm` block
- **Dispatcher**: `bin/didio` gains `vm)` routing

## Wave Manifest

- **Wave 0**: F58-T01 (config block + dispatcher wiring)
- **Wave 1**: F58-T02, F58-T03 (vm-manager lib, vm-executor lib — independent)
- **Wave 2**: F58-T04 (CLI + E2E tests)
- **Wave 3**: F58-T05 (diagrams + docs)

## Global Acceptance Criteria

1. `didio vm list` shows configured VMs or "VM management disabled"
2. `didio vm check` tests connectivity (loopback for localhost)
3. `didio vm exec localhost "echo hello"` executes locally and returns "hello"
4. `didio vm sync localhost` syncs project to temp dir
5. `didio vm status` shows pool summary
6. All commands are no-ops when `vm.enabled: false`
7. Loopback mode enables full testing without SSH
8. E2E test suite passes with localhost loopback
9. No external dependencies beyond SSH/scp

## Diagrams

- `docs/diagrams/F58-architecture.mmd` — VM abstraction layers and data flow
- `docs/diagrams/F58-journey.mmd` — User journey for VM management commands
