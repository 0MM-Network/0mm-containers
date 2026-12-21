#!/usr/bin/env bats

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  WORK_TMP="$(mktemp -d)"
}

teardown() {
  rm -rf "$WORK_TMP"
}

@test "AGENTS.md declares comments: forbidden" {
  grep -Eq '^comments:[[:space:]]*forbidden$' "$REPO_ROOT/AGENTS.md"
}

@test "AGENTS.md declares gherkin-runner:" {
  grep -Eq '^gherkin-runner:[[:space:]]+.+$' "$REPO_ROOT/AGENTS.md"
}

@test "AGENTS.md declares shell-runner: bats" {
  grep -Eq '^shell-runner:[[:space:]]*bats$' "$REPO_ROOT/AGENTS.md"
}

@test "lint-no-comments rejects explanatory comment in file mode" {
  cat >"$WORK_TMP/bad.sh" <<'EOF'
#!/usr/bin/env bash
# explain why this runs
echo ok
EOF
  run "$REPO_ROOT/bin/lint-no-comments" --files "$WORK_TMP/bad.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"bad.sh:2:"* ]]
}

@test "lint-no-comments allows shebang, pragmas, and clean code" {
  cat >"$WORK_TMP/good.sh" <<'EOF'
#!/usr/bin/env bash
# shellcheck disable=SC2034
# SPDX-License-Identifier: MIT
VAR="value"
echo "$VAR"
EOF
  cat >"$WORK_TMP/good.py" <<'EOF'
#!/usr/bin/env python3
# noqa: E501
# type: ignore
# pragma: no cover
x = 1
EOF
  run "$REPO_ROOT/bin/lint-no-comments" --files "$WORK_TMP/good.sh" "$WORK_TMP/good.py"
  [ "$status" -eq 0 ]
}

@test "lint-no-comments ratchets against git base ref" {
  git -C "$WORK_TMP" init -q
  git -C "$WORK_TMP" config user.email "test@example.com"
  git -C "$WORK_TMP" config user.name "Test"
  cat >"$WORK_TMP/app.sh" <<'EOF'
#!/usr/bin/env bash
# pre-existing legacy comment
echo old
EOF
  git -C "$WORK_TMP" add app.sh
  git -C "$WORK_TMP" commit -q -m "base"

  cat >"$WORK_TMP/app.sh" <<'EOF'
#!/usr/bin/env bash
# pre-existing legacy comment
echo updated
EOF
  run bash -c "cd '$WORK_TMP' && '$REPO_ROOT/bin/lint-no-comments' --base HEAD"
  [ "$status" -eq 0 ]

  cat >"$WORK_TMP/app.sh" <<'EOF'
#!/usr/bin/env bash
# pre-existing legacy comment
# newly added forbidden comment
echo updated
EOF
  run bash -c "cd '$WORK_TMP' && '$REPO_ROOT/bin/lint-no-comments' --base HEAD"
  [ "$status" -eq 1 ]
  [[ "$output" == *"app.sh"* ]]
}

@test "lint-no-comments fails closed on missing file" {
  run "$REPO_ROOT/bin/lint-no-comments" --files "$WORK_TMP/does-not-exist.sh"
  [ "$status" -eq 2 ]
  [[ "$output" == *"does-not-exist.sh"* ]]
}

@test "gherkin-run fails on feature with zero executed steps" {
  mkdir -p "$WORK_TMP/steps"
  cat >"$WORK_TMP/empty.feature" <<'EOF'
Feature: Empty feature
  Scenario: No steps here
EOF
  run "$REPO_ROOT/bin/gherkin-run" --steps "$WORK_TMP/steps" "$WORK_TMP/empty.feature"
  [ "$status" -eq 1 ]
  [[ "$output" == *"0 steps"* ]]
}

@test "gherkin-run fails on undefined step" {
  mkdir -p "$WORK_TMP/steps"
  cat >"$WORK_TMP/undef.feature" <<'EOF'
Feature: Undefined step feature
  Scenario: Missing binding
    Given a step with no definition
EOF
  run "$REPO_ROOT/bin/gherkin-run" --steps "$WORK_TMP/steps" "$WORK_TMP/undef.feature"
  [ "$status" -ne 0 ]
  [[ "$output" == *"undefined"* ]]
}

@test "gherkin-run fails on pending step" {
  mkdir -p "$WORK_TMP/steps"
  cat >"$WORK_TMP/steps/s.sh" <<'EOF'
step '^a pending step$' handle_pending
handle_pending() {
  step_pending
}
EOF
  cat >"$WORK_TMP/pending.feature" <<'EOF'
Feature: Pending step feature
  Scenario: Pending
    Given a pending step
EOF
  run "$REPO_ROOT/bin/gherkin-run" --steps "$WORK_TMP/steps" "$WORK_TMP/pending.feature"
  [ "$status" -ne 0 ]
  [[ "$output" == *"pending"* ]]
}

@test "gherkin-run fails on skipped step" {
  mkdir -p "$WORK_TMP/steps"
  cat >"$WORK_TMP/steps/s.sh" <<'EOF'
step '^a skipped step$' handle_skipped
handle_skipped() {
  step_skipped
}
EOF
  cat >"$WORK_TMP/skipped.feature" <<'EOF'
Feature: Skipped step feature
  Scenario: Skipped
    Given a skipped step
EOF
  run "$REPO_ROOT/bin/gherkin-run" --steps "$WORK_TMP/steps" "$WORK_TMP/skipped.feature"
  [ "$status" -ne 0 ]
  [[ "$output" == *"skipped"* ]]
}

@test "gherkin-run passes valid executed feature with non-vacuous counts" {
  mkdir -p "$WORK_TMP/steps"
  cat >"$WORK_TMP/steps/s.sh" <<'EOF'
step '^value is ([0-9]+)$' set_val
step '^value equals ([0-9]+)$' check_val
set_val() {
  VAL="$1"
}
check_val() {
  [ "$VAL" = "$1" ]
}
EOF
  cat >"$WORK_TMP/ok.feature" <<'EOF'
Feature: Passing feature
  Scenario: Simple arithmetic
    Given value is 42
    Then value equals 42
EOF
  run "$REPO_ROOT/bin/gherkin-run" --steps "$WORK_TMP/steps" "$WORK_TMP/ok.feature"
  [ "$status" -eq 0 ]
  [[ "$output" == *"1 scenario (1 passed)"* ]]
  [[ "$output" == *"2 steps (2 passed)"* ]]
}

@test "gherkin-run passes default repo active features" {
  run bash -c "cd '$REPO_ROOT' && ./bin/gherkin-run"
  [ "$status" -eq 0 ]
  [[ "$output" =~ [1-9][0-9]*\ steps?\ \( ]]
}

@test "render-features.py --check fails on missing or stale markdown and passes when fresh" {
  cat >"$WORK_TMP/sample.feature" <<'EOF'
Feature: Sample spec
  Scenario: One
    Given a precondition
    Then an outcome
EOF
  run /usr/bin/python3 "$REPO_ROOT/bin/render-features.py" --check "$WORK_TMP/sample.feature"
  [ "$status" -eq 1 ]
  [[ "$output" == *"missing:"* ]]

  run /usr/bin/python3 "$REPO_ROOT/bin/render-features.py" "$WORK_TMP/sample.feature"
  [ "$status" -eq 0 ]
  [ -f "$WORK_TMP/sample.md" ]

  run /usr/bin/python3 "$REPO_ROOT/bin/render-features.py" --check "$WORK_TMP/sample.feature"
  [ "$status" -eq 0 ]

  printf 'stale\n' >>"$WORK_TMP/sample.md"
  run /usr/bin/python3 "$REPO_ROOT/bin/render-features.py" --check "$WORK_TMP/sample.feature"
  [ "$status" -eq 1 ]
  [[ "$output" == *"drifted:"* ]]
}

@test "render-features.py --check passes on all committed docs/features" {
  run /usr/bin/python3 "$REPO_ROOT/bin/render-features.py" --check "$REPO_ROOT/docs/features"
  [ "$status" -eq 0 ]
}

