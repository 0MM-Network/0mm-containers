#!/usr/bin/env bats
# Contract for shims/python3.toml, the python3 shim manifest for bin/0mm-run
# (0mm-containers ADR 0002).
# Run: bats test/unit/python3_manifest.bats
# The argv checks put a fake podman on PATH that records every podman run
# argument, one per line, and exits 0 without running the tool. The smoke test
# without running the tool. The smoke test runs the real rootless podman.

setup() {
  PKG="$(CDPATH= cd -- "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  RUN="${PKG}/bin/0mm-run"
  SCHEMA="${PKG}/shims/manifest.schema"
  PY="${PKG}/shims/python3.toml"
  REAL_PATH="$PATH"
}

# Print the value of one manifest key, without its quotes.
manifest_value() {
  sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$PY" | sed 's/^"//; s/"$//'
}

# Print the keys the schema requires.
required_keys() {
  awk '$1 !~ /^#/ && NF == 4 && $3 == "required" { print $1 }' "$SCHEMA"
}

use_fake_podman() {
  FAKEBIN="${BATS_TEST_TMPDIR}/fakebin"
  mkdir -p "$FAKEBIN"
  export FAKE_RUN_LOG="${BATS_TEST_TMPDIR}/podman-run.args"
  cat > "${FAKEBIN}/podman" <<'FAKE'
#!/usr/bin/env bash
case "$1" in
  info) echo true ;;
  run)
    shift
    printf '%s\n' "$@" > "$FAKE_RUN_LOG"
    exit 0
    ;;
  *) exit 99 ;;
esac
FAKE
  chmod +x "${FAKEBIN}/podman"
  export PATH="${FAKEBIN}:${PATH}"
  WORK="${BATS_TEST_TMPDIR}/work"
  mkdir -p "$WORK"
  cd "$WORK"
  unset AI_ROOT OMM_BOT
  export XDG_RUNTIME_DIR="${BATS_TEST_TMPDIR}/xdg"
  mkdir -m 700 "$XDG_RUNTIME_DIR"
}

refused() {
  [ "$status" -eq 2 ] || { echo "expected exit 2, got $status: $output"; return 1; }
  [[ "$output" == *"0mm-run: refused: "* ]] || { echo "no refusal message: $output"; return 1; }
  [ ! -e "$FAKE_RUN_LOG" ] || { echo "podman run was called"; cat "$FAKE_RUN_LOG"; return 1; }
}

@test "shims/python3.toml exists and declares every key the schema requires" {
  [ -f "$PY" ]
  for key in $(required_keys); do
    grep -Eq "^[[:space:]]*${key}[[:space:]]*=" "$PY" || { echo "missing required key $key"; return 1; }
  done
}

@test "shims/python3.toml runs python3 from a digest-pinned docker.io/library/python with no network" {
  [ -f "$PY" ]
  [ "$(manifest_value runtime)" = "podman" ]
  [[ "$(manifest_value image)" =~ ^docker\.io/library/python@sha256:[0-9a-f]{64}$ ]]
  grep -Eq '^[[:space:]]*command[[:space:]]*=[[:space:]]*\[[[:space:]]*"python3"[[:space:]]*\][[:space:]]*$' "$PY"
  [ "$(manifest_value network)" = "none" ]
}

@test "shims/python3.toml declares no forbidden or unknown key" {
  [ -f "$PY" ]
  while IFS= read -r line; do
    [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]] && continue
    [[ "$line" =~ ^[[:space:]]*([A-Za-z0-9_]+)[[:space:]]*= ]] || { echo "unparsable line: $line"; return 1; }
    key="${BASH_REMATCH[1]}"
    row="$(awk -v k="$key" '$1 == k && NF == 4 { print $3 }' "$SCHEMA")"
    [ -n "$row" ] || { echo "unknown manifest key $key"; return 1; }
    [ "$row" != forbidden ] || { echo "forbidden manifest key $key"; return 1; }
  done < "$PY"
}

@test "0mm-run accepts shims/python3.toml and passes python3 arguments through" {
  use_fake_podman
  run "$RUN" "$PY" --version
  [ "$status" -eq 0 ]
  grep -qxF -- "$(manifest_value image)" "$FAKE_RUN_LOG"
  [ "$(tail -n 2 "$FAKE_RUN_LOG" | tr '\n' ' ')" = "python3 --version " ]
}

@test "shims/python3.toml yields the exact hardened podman run argument list" {
  use_fake_podman
  run "$RUN" "$PY" script.py
  [ "$status" -eq 0 ]
  image="$(manifest_value image)"
  expected="--rm
--userns=keep-id
--cap-drop=all
--security-opt=no-new-privileges
--read-only
--network=none
--pids-limit=1024
--memory=4g
--cpus=2
--volume=${WORK}:/work
--workdir=/work
${image}
python3
script.py"
  diff <(echo "$expected") "$FAKE_RUN_LOG"
}

@test "forbidden override arguments are refused with exit 2 for shims/python3.toml" {
  use_fake_podman
  for arg in --privileged --cap-add=SYS_ADMIN --security-opt=seccomp=unconfined \
             --network=host --volume=/:/host --userns=host --device=/dev/kvm; do
    rm -f "$FAKE_RUN_LOG"
    run "$RUN" "$PY" "$arg" script.py
    refused
    [[ "$output" == *"argument $arg is not allowed"* ]]
  done
}

@test "live: a stdlib script reads a sibling directory under /work and leaves no artifacts" {
  [ -f "$PY" ]
  command -v podman > /dev/null || { echo "podman is required for the live smoke test"; return 1; }
  PATH="$REAL_PATH"
  export PATH
  TMP="${BATS_TEST_TMPDIR}/smoke"
  mkdir -p "${TMP}/scripts" "${TMP}/sibling"
  printf 'alpha\nbeta\ngamma\n' > "${TMP}/sibling/data.txt"
  cat > "${TMP}/scripts/count_lines.py" <<'PYCODE'
import json
from pathlib import Path

sibling = Path(__file__).resolve().parent.parent / "sibling" / "data.txt"
lines = sibling.read_text(encoding="utf-8").splitlines()
print(json.dumps({"sibling": sibling.name, "lines": len(lines), "last": lines[-1]}))
PYCODE
  cd "$TMP"
  before_files="$(find . -printf '%P\n' | sort)"
  before_containers="$(podman ps -aq --no-trunc | sort)"

  run "$RUN" "$PY" scripts/count_lines.py
  [ "$status" -eq 0 ]
  [ "$output" = '{"sibling": "data.txt", "lines": 3, "last": "gamma"}' ]

  after_files="$(find . -printf '%P\n' | sort)"
  [ "$before_files" = "$after_files" ] || diff <(echo "$before_files") <(echo "$after_files")
  after_containers="$(podman ps -aq --no-trunc | sort)"
  [ "$before_containers" = "$after_containers" ]
}
