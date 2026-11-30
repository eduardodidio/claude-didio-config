# PRD: F83 -- Agent Marketplace

## Problem

Teams build custom plugins and agent extensions for the didio framework, but
there is no structured way to discover, share, install, or rate these plugins
across teams. Knowledge stays siloed within individual projects. Teams duplicate
effort building similar capabilities without knowing others have already solved
the same problem.

## Solution

A marketplace system that:

1. **Maintains a shared registry** (`~/.didio/marketplace-registry.json`) of
   published plugins with metadata: name, version, description, author, tags,
   source path, ratings, and install count.
2. **Publishes plugins** by reading a `plugin.json` manifest from a plugin
   directory and registering it in the shared marketplace registry.
3. **Browses and searches** the registry by name, description, or tags, with
   formatted table output showing version, rating, and install count.
4. **Installs plugins** from the registry source path to the local project
   `plugins/` directory, incrementing the install counter.
5. **Rates plugins** with a 1-5 star system, maintaining rolling average.
6. **Scans marketplace health** via four scanners: registry stats, installed
   vs registry comparison (custom/available/outdated), quality signals (README,
   tests, version, description), and adoption metrics (install counts, rating
   distributions, low-rated flags).
7. **Creates War Room cards** when scanners detect issues (low-rated plugins,
   quality problems).

## User Stories

- As a **developer**, I want to browse available plugins so I can avoid
  building something that already exists.
- As a **team lead**, I want to publish our team's plugin to the marketplace
  so other teams can discover and install it.
- As an **operator**, I want to rate plugins so the community knows which
  ones are high quality.
- As a **tech lead**, I want to scan marketplace health to detect low-quality
  or outdated plugins being used across projects.

## Acceptance Criteria

1. `mkt_publish` reads `plugin.json` and adds entry to registry.
2. `mkt_browse` lists all plugins with metadata table.
3. `mkt_search` finds plugins by name, description, or tag match.
4. `mkt_install` copies plugin to local `plugins/` and increments install count.
5. `mkt_rate` adds rating and updates average.
6. `mkt_info` shows detailed plugin information.
7. Four scanners report registry stats, installed comparison, quality signals,
   and adoption metrics.
8. Report writer produces valid JSON with all scanner results.
9. CLI supports all subcommands: browse, publish, install, rate, search, info, scan.
10. Config block in `didio.config.json` with enabled, registry_path, min_quality_score.
11. Tests: 12 TAP E2E tests covering all functionality.
12. Diagrams: architecture and user journey.

## Non-Goals

- Remote registry (HTTP-based marketplace server) -- future feature.
- Plugin dependency resolution -- plugins are self-contained.
- Automatic plugin updates -- manual install for now.
- Plugin sandboxing or security scanning -- trust-based for v1.
