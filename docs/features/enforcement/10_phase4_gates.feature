@unit @enforcement
Feature: Phase 4 engineering-mode enforcement gates
  Owned code in 0mm-containers declares its policy in AGENTS.md and enforces
  comment prohibition, non-vacuous executable Gherkin specs, and fresh Markdown docs.

  Rule: AGENTS.md declares repository policy keys

    Scenario: Root AGENTS.md declares comments, gherkin-runner, and shell-runner
      Given the repository root
      Then AGENTS.md declares key "comments" with value "forbidden"
      And AGENTS.md declares key "gherkin-runner" with value "bin/gherkin-run"
      And AGENTS.md declares key "shell-runner" with value "bats"

  Rule: Ratcheted no-comments lint blocks explanatory comments

    Scenario: Enforcement scripts pass no-comments lint
      Given the repository root
      When lint-no-comments checks "bin/lint-no-comments"
      Then the command exits 0
      When lint-no-comments checks "bin/gherkin-run"
      Then the command exits 0
      When lint-no-comments checks "bin/render-features.py"
      Then the command exits 0

  Rule: Rendered Markdown documentation stays fresh

    Scenario: All committed feature files have fresh rendered Markdown
      Given the repository root
      When render-features checks "docs/features"
      Then the command exits 0

