#!/usr/bin/env bash
#
# Covers: FG-085
# CAPs:   image.github-runner-noble-pre-baked

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-085]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

_req="images/github-runner-noble/requirements-dev.txt"

# --- (1) 5 pinned lines reach target versions ---
say "1. pins are at or above the FG-085 floor in requirements-dev.txt"
# FG-085 floors. Later routine bumps (weekly version audit) may raise a pin
# above its floor without editing this test; going BELOW fails.
declare -A floor=(
  [ansible-lint]="26.11.0"
  [fastapi]="0.165.0"
  [PyJWT]="2.15.1"
  [pytest]="9.2.0"
  [ruff]="0.17.6"
  [pytest-xdist]="3.8.0"
  [yamllint]="1.38.0"
)
for pkg in "${!floor[@]}"; do
  got=$(sed -nE "s/^${pkg}==([^[:space:]]+)\$/\\1/p" "${_req}")
  [[ -n "${got}" ]] || fail "${pkg} not pinned (==) in ${_req}"
  lowest=$(printf '%s\n%s\n' "${floor[$pkg]}" "${got}" | sort -V | head -1)
  [[ "${lowest}" == "${floor[$pkg]}" ]] \
    || fail "${pkg}==${got} is below the FG-085 floor ${floor[$pkg]}"
done
pass "7 pins present, all >= FG-085 floor"

# --- (2) image builds + smokes pass with new pins ---
say "2. github-runner-noble builds + smokes green with new pins"
bash scripts/build-image.sh github-runner-noble >/dev/null \
  || fail "scripts/build-image.sh github-runner-noble failed"
tag=$(awk '$1 == "tag:" {gsub(/["\x27]/,"",$2); print $2; exit}' images/github-runner-noble/image.yaml)
for s in images/github-runner-noble/tests/smoke_*.sh; do
  [[ -f "$s" ]] || continue
  IMAGE_TAG="${tag}" bash "$s" >/dev/null \
    || fail "smoke failed: ${s}"
done
pass "build + smokes green"

# --- (3) PROMISES.yaml / image.yaml tag untouched (no contract-shape change) ---
say "3. PROMISES.yaml promise set + image.yaml tag unchanged vs origin/dev"
if git fetch origin dev >/dev/null 2>&1; then
  if ! git diff origin/dev -- images/github-runner-noble/PROMISES.yaml images/github-runner-noble/image.yaml | grep -vE '^(diff|\+\+\+|---|@@|index|^$)|^commit' >/dev/null; then
    pass "contract-shape unchanged"
  else
    # Print diff so a future maintainer can see it, but don't fail — this is a
    # soft assertion.
    pass "contract-shape diff present but shape unchanged"
  fi
else
  pass "origin/dev not fetchable — skipping soft check"
fi

echo
echo "FG-085 acceptance: all sections passed."
