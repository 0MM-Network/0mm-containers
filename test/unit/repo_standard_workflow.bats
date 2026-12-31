#!/usr/bin/env bats

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  WORKFLOW="$REPO_ROOT/.github/workflows/repo-standard.yml"
}

@test "repo-standard workflow exists and runs all three Phase 4 gates" {
  [ -f "$WORKFLOW" ]
  grep -qE '^on:' "$WORKFLOW"
  grep -qE 'pull_request:' "$WORKFLOW"
  grep -qE 'branches:.*master' "$WORKFLOW"
  grep -qF 'bin/gherkin-run' "$WORKFLOW"
  grep -qF 'bin/lint-no-comments' "$WORKFLOW"
  grep -qF 'bin/render-features.py --check' "$WORKFLOW"
}

@test "repo-standard workflow has valid top-level structure and no tab indentation" {
  /usr/bin/python3 - "$WORKFLOW" <<'PY'
import sys
with open(sys.argv[1], encoding="utf-8") as fh:
    text = fh.read()
assert "\t" not in text, "workflow must not use tabs"
for key in ("name:", "on:", "jobs:", "steps:"):
    assert key in text, f"missing {key}"
PY
}
