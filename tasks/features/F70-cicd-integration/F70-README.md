# F70 -- CI/CD Pipeline Integration

**Status:** done

## Summary

Integrate the didio pipeline with CI/CD systems: generate GitHub Actions
workflows that run `didio run-pipeline` on PRs, Jenkins integration via
webhook, and pipeline results as PR checks/comments.

## Deliverables

1. `lib/cicd-engine.sh` -- Core CI/CD integration library with config reading,
   GitHub workflow generation, results formatting, PR commenting, Jenkins
   triggers, and DOB regression checking.

2. `bin/didio-cicd.sh` -- CLI entry point for all CI/CD subcommands:
   status, generate, results, post-results, trigger.

3. `templates/github-workflow-base.yml` -- Reusable GitHub Actions workflow
   template with didio setup, pipeline execution, and results posting.

4. `templates/github-workflow-feature.yml` -- Per-feature workflow template
   triggered on PR paths matching feature directories.

5. `templates/jenkins-pipeline.groovy` -- Jenkinsfile template with setup,
   pipeline execution, results, and artifact archiving.

6. `tests/F70-cicd-integration.sh` -- 15 E2E tests in TAP format validating
   config, CLI dispatch, engine functions, template existence, workflow
   generation, results formatting, and help text.

7. `docs/diagrams/F70-architecture.mmd` -- Architecture diagram showing CLI,
   engine, templates, external systems, and pipeline data flow.

8. `docs/diagrams/F70-journey.mmd` -- User journey diagram showing GitHub
   Actions flow, Jenkins flow, and manual CLI flow.

## Configuration

Add `cicd` block to `didio.config.json`:

```json
"cicd": {
  "enabled": false,
  "github_actions": { "enabled": false, ... },
  "jenkins": { "enabled": false, ... },
  "results": { "post_to_pr": true, ... }
}
```

## CLI Usage

```bash
didio cicd status                       # Show config summary
didio cicd generate                     # Generate all workflow files
didio cicd generate --feature F70       # Generate for specific feature
didio cicd results F70                  # Format pipeline results
didio cicd post-results F70 --pr 42     # Post to PR comment
didio cicd trigger F70                  # Trigger Jenkins build
```
