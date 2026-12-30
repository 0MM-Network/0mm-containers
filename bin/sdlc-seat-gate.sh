#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
test -f "$root/.github/sdlc.yml"
test -f "$root/.github/sdlc-seats.yml"
test -f "$root/.github/signoff.yml"
grep -q '^version: 1$' "$root/.github/sdlc.yml"
grep -q '^version: 1$' "$root/.github/sdlc-seats.yml"
grep -q '^version: 1$' "$root/.github/signoff.yml"
for seat in architect eng grilla pm research review; do
  grep -q "^${seat}: " "$root/.github/sdlc-seats.yml"
done
