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


copy_repo() {
  mkdir -p "$WORK_TMP/repo"
  (cd "$REPO_ROOT" && git ls-files -z | tar --null -T - -cf -) | tar -xf - -C "$WORK_TMP/repo"
}

@test "round2: legacy-opt-out.list lists the 27 legacy features by exact existing .feature path" {
  list="$REPO_ROOT/test/features/legacy-opt-out.list"
  n=0
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    [[ "$line" != \#* ]] || continue
    n=$((n + 1))
    [[ "$line" == *.feature ]] || { echo "not an exact .feature path: $line"; false; }
    [[ "$line" != */ ]] || { echo "directory prefix: $line"; false; }
    [ -f "$REPO_ROOT/$line" ] || { echo "missing: $line"; false; }
  done <"$list"
  [ "$n" -eq 27 ]
  expected="$(cd "$REPO_ROOT" && git ls-files 'docs/features/*.feature' | grep -v '^docs/features/enforcement/' | LC_ALL=C sort)"
  actual="$(grep -v '^#' "$list" | grep -v '^$' | LC_ALL=C sort)"
  [ "$actual" = "$expected" ]
}

@test "round2: AGENTS.md documents the exact-path scoped opt-out" {
  grep -q 'legacy-opt-out.list' "$REPO_ROOT/AGENTS.md"
  grep -Eqi 'exact' "$REPO_ROOT/AGENTS.md"
  ! sed -n '/^## Policy enforcement$/,$p' "$REPO_ROOT/AGENTS.md" | grep -Eq 'docs/features/(bootstrap-genericity|python-shim-pytest|vault0-test-server|bootstrap-private-subrepo)/`'
}

@test "round2: gherkin-run rejects opt-out entries that are not exact existing .feature paths" {
  copy_repo
  bad_entries=(
    "docs/features/python-shim-pytest/"
    "docs/features/python-shim-pytest"
    "docs/features/python-shim-pytest/*"
    "docs/features/python-shim-pytest/README.md"
    "docs/features/python-shim-pytest/99_missing.feature"
    "/docs/features/python-shim-pytest/10_single_image_contract.feature"
    "../outside.feature"
  )
  for entry in "${bad_entries[@]}"; do
    { (cd "$REPO_ROOT" && git ls-files 'docs/features/*.feature' | grep -v '^docs/features/enforcement/'); printf '%s\n' "$entry"; } >"$WORK_TMP/bad.list"
    run "$WORK_TMP/repo/bin/gherkin-run" --opt-out "$WORK_TMP/bad.list"
    echo "entry=$entry status=$status output=$output"
    [ "$status" -ne 0 ]
    [[ "$output" == *"opt-out"* ]]
  done
}

@test "round2: gherkin-run fails on a new unlisted feature inside a legacy directory" {
  copy_repo
  cat >"$WORK_TMP/repo/docs/features/python-shim-pytest/99_new.feature" <<'EOF'
Feature: New unlisted feature
  Scenario: Undefined
    Given a step with no definition
EOF
  "$WORK_TMP/repo/bin/render-features.py" "$WORK_TMP/repo/docs/features"
  run "$WORK_TMP/repo/bin/gherkin-run"
  echo "status=$status output=$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *"99_new.feature"* ]]
}

@test "round2: gherkin-run fails on a new unlisted feature directory" {
  copy_repo
  mkdir -p "$WORK_TMP/repo/docs/features/brand-new"
  cat >"$WORK_TMP/repo/docs/features/brand-new/10_new.feature" <<'EOF'
Feature: New directory feature
  Scenario: Undefined
    Given a step with no definition
EOF
  "$WORK_TMP/repo/bin/render-features.py" "$WORK_TMP/repo/docs/features"
  run "$WORK_TMP/repo/bin/gherkin-run"
  echo "status=$status output=$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *"10_new.feature"* ]]
}

@test "round2: gherkin-run fails on unrecognised step lines inside a scenario" {
  mkdir -p "$WORK_TMP/steps"
  cat >"$WORK_TMP/steps/ok.sh" <<'EOF'
step '^ok step$' ok_step
ok_step() {
  return 0
}
EOF
  for bad in "Or ok step" "but ok step" "given ok step" "ok step without keyword"; do
    printf 'Feature: Bad line\n  Scenario: Bad\n    Given ok step\n    %s\n' "$bad" >"$WORK_TMP/bad.feature"
    run "$REPO_ROOT/bin/gherkin-run" --steps "$WORK_TMP/steps" "$WORK_TMP/bad.feature"
    echo "bad=$bad status=$status output=$output"
    [ "$status" -ne 0 ]
    [[ "$output" == *"unrecognised"* ]]
  done
}

@test "round2: gherkin-run still accepts docstrings, tables, comments, tags, and descriptions" {
  mkdir -p "$WORK_TMP/steps"
  cat >"$WORK_TMP/steps/ok.sh" <<'EOF'
step '^ok step$' ok_step
ok_step() {
  return 0
}
EOF
  cat >"$WORK_TMP/good.feature" <<'EOF'
@unit
Feature: Good lines
  A feature description line
  Or a description line starting with Or

  Scenario: With extras
    Some scenario description
    Given ok step
      | a | b |
      | 1 | 2 |
    And ok step
      """
      Or inside a docstring
      but also inside
      """
    # a comment
    @tag
    Then ok step
EOF
  run "$REPO_ROOT/bin/gherkin-run" --steps "$WORK_TMP/steps" "$WORK_TMP/good.feature"
  echo "status=$status output=$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"3 steps (3 passed)"* ]]
}
