# PRD: F82 -- Plugin SDK: Custom Agent Creation API

## Summary

A plugin system for creating, installing, and managing custom squad agents
within the didio framework. Plugins are self-contained directories with a
manifest (`plugin.json`), optional scanner (`scanner.sh`), and documentation.

## Problem

The didio framework has many built-in agents (Bravo through Kilo), but there
is no standard way for teams to create their own custom agents or scanners.
Teams need a supported plugin API that integrates with the existing squad
scan infrastructure and War Room card system.

## Solution

### Plugin Structure

Each plugin lives in `plugins/<name>/` and contains:
- `plugin.json` -- manifest with name, version, scanners, commands
- `scanner.sh` -- bash script sourced at load time (optional)
- `README.md` -- documentation

### Plugin Lifecycle

1. **Create**: `didio plugin create <name>` scaffolds from templates
2. **Develop**: Edit plugin.json and scanner.sh
3. **Validate**: `didio plugin validate <name>` checks structure
4. **Load**: `plugin_load <name>` sources scanner.sh into the runtime
5. **Scan**: `didio plugin scan` runs health checks across all plugins
6. **Install**: `didio plugin install <path>` copies external plugins
7. **Remove**: `didio plugin remove <name>` uninstalls

### Integration Points

- Scanner results feed into the standard report/card pipeline
- War Room cards created for plugin health issues
- Configuration in `didio.config.json` under `plugins` key
- CLI via `didio plugin <subcommand>`

## Configuration

```json
{
  "plugins": {
    "enabled": false,
    "dir": "plugins",
    "auto_load": true,
    "allow_network_install": false,
    "max_plugins": 20
  }
}
```

## Acceptance Criteria

- [ ] Library `lib/plugin-loader.sh` with all core functions
- [ ] Template files in `templates/plugin/`
- [ ] CLI `bin/didio-plugin.sh` with all subcommands
- [ ] Registration in `bin/didio`
- [ ] Config block in `didio.config.json`
- [ ] 4 scanners: installed, health, updates, conflicts
- [ ] Report writer and card creator follow standard pattern
- [ ] 12 TAP tests passing
- [ ] Architecture and journey diagrams
