# F57 — Multi-LLM Provider Abstraction: OpenAI + Gemini

**Status:** done

## Goal

Extend the framework's provider abstraction to support OpenAI and Gemini alongside
the existing Claude and Codex providers. Teams using different LLM vendors can
configure their preferred provider per role without modifying framework code.
Claude remains the default and fully functional provider; OpenAI and Gemini are
"ready to wire" -- drivers exist, config schema supports them, and all routing
logic works, but no live API calls are made without valid credentials.

## Architecture Impact

- **`drivers/`** — two new driver scripts (`openai-driver.sh`, `gemini-driver.sh`)
  following the existing `DRIVER_CONTRACT.md`
- **`didio.config.json`** — expanded `providers` section with `enabled`, `api_key_env`,
  `base_url` fields per provider
- **`bin/didio-config-lib.sh`** — new helpers for provider metadata (enabled, api_key_env)
- **`bin/didio-llm.sh`** — new CLI surface (`didio llm list|test|validate`)
- **`bin/didio`** — new dispatch entry for `llm` subcommand
- **`bin/didio-providers.sh`** — enhanced output showing enabled/disabled + API key status
- **`lib/validate-config.sh`** — provider schema validation for new fields

## Wave Manifest

- **Wave 0**: F57-T01 (config evolution + config-lib helpers)
- **Wave 1**: F57-T02, F57-T03, F57-T04 (OpenAI driver, Gemini driver, CLI surface)
- **Wave 2**: F57-T05 (E2E tests + diagrams)

## Acceptance Criteria

- [x] `didio llm list` shows all providers with enabled/disabled + API key status
- [x] `didio llm validate` confirms all model->provider mappings resolve
- [x] `didio llm test claude` returns success (Claude CLI available)
- [x] `didio llm test openai` returns "not configured" (no API key)
- [x] `didio llm test gemini` returns "not configured" (no API key)
- [x] spawn-agent correctly routes to Claude provider (existing behavior preserved)
- [x] Provider abstraction allows adding new providers by dropping a driver file
- [x] E2E tests with mock providers covering routing, fallback, validation
- [x] No external API calls in tests -- all mocked

## Diagrams

- `docs/diagrams/F57-architecture.mmd` — provider dispatch data flow
- `docs/diagrams/F57-journey.mmd` — operator journey for multi-LLM configuration
