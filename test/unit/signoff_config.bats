#!/usr/bin/env bats
# PR sign-off gates for this repo: .github/signoff.yml, read by signoff-merge.
# Run: bats test/unit/signoff_config.bats
# The real validator runs when SIGNOFF_MERGE names it or signoff-merge is on PATH.

setup() {
  REPO="$(CDPATH= cd -- "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  CFG="${REPO}/.github/signoff.yml"
  cd "$REPO"
}

# Print the config without comment lines or trailing comments.
body() {
  sed -e 's/[[:space:]]#.*$//' -e '/^[[:space:]]*#/d' "$CFG"
}

# Print one line per rule: "path,path => gate, gate".
rules() {
  body | awk '
    function flush() { if (have) print paths " => " gates }
    /^[[:space:]]*-[[:space:]]*paths:/ {
      flush(); have = 1; inpaths = 1; paths = ""; gates = ""
      sub(/^[[:space:]]*-[[:space:]]*paths:[[:space:]]*/, ""); gsub(/[][" ]/, ""); paths = $0
      next
    }
    /^[[:space:]]*gates:/ {
      inpaths = 0
      sub(/^[[:space:]]*gates:[[:space:]]*/, ""); gsub(/[]["]/, ""); gates = $0
      next
    }
    /^[[:space:]]*-[[:space:]]/ {
      v = $0; sub(/^[[:space:]]*-[[:space:]]*/, "", v); gsub(/[" ]/, "", v)
      if (inpaths) paths = (paths == "" ? v : paths "," v)
      next
    }
    END { flush() }
  '
}

@test "signoff config exists" {
  [ -f "$CFG" ]
}

@test "signoff config declares version 1 and human_gates [mark]" {
  [ -f "$CFG" ]
  body | grep -qx 'version: 1'
  body | grep -qx 'human_gates: \[mark\]'
}

@test "signoff config gates exactly the four approved rules, with the secrets paths under Secrets-Steward" {
  [ -f "$CFG" ]
  run rules
  [ "$status" -eq 0 ]
  expected='.github/signoff.yml,.github/CODEOWNERS,.github/workflows/ => Secrets-Steward, ai-architect, mark
docs/adr/ => ai-architect, mark
bin/0mm-run,bin/lib/0mm-run/,bin/lib/git-subrepo-push-auth,shims/,vault/,docs/features/vault0-test-server/ => Secrets-Steward, ai-architect
** => ai-architect'
  [ "$output" = "$expected" ]
}

@test "signoff-merge --validate-config accepts the config" {
  [ -f "$CFG" ]
  validator="${SIGNOFF_MERGE:-$(command -v signoff-merge || true)}"
  if [ -z "$validator" ]; then
    skip "signoff-merge not available (set SIGNOFF_MERGE or add it to PATH)"
  fi
  run "$validator" --validate-config "$CFG"
  echo "$output"
  [ "$status" -eq 0 ]
}
