step '^the repository root$' step_repo_root
step '^AGENTS\.md declares key "([^"]+)" with value "([^"]+)"$' step_agents_key
step '^lint-no-comments checks "([^"]+)"$' step_lint_file
step '^render-features checks "([^"]+)"$' step_render_check
step '^the command exits ([0-9]+)$' step_exit_code

step_repo_root() {
  [ -d "$REPO_ROOT" ]
  [ -f "$REPO_ROOT/AGENTS.md" ]
}

step_agents_key() {
  local key="$1"
  local val="$2"
  grep -Eq "^${key}:[[:space:]]*${val}$" "$REPO_ROOT/AGENTS.md"
}

step_lint_file() {
  local rel="$1"
  LAST_RC=0
  "$REPO_ROOT/bin/lint-no-comments" --files "$REPO_ROOT/$rel" >/dev/null 2>&1 || LAST_RC=$?
}

step_render_check() {
  local rel="$1"
  local py="/usr/bin/python3"
  [ -x "$py" ] || py="$(command -v python3)"
  LAST_RC=0
  "$py" "$REPO_ROOT/bin/render-features.py" --check "$REPO_ROOT/$rel" >/dev/null 2>&1 || LAST_RC=$?
}

step_exit_code() {
  local expected="$1"
  [ "${LAST_RC:-1}" -eq "$expected" ]
}

