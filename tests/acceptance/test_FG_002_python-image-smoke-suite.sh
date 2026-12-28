#!/usr/bin/env bash
#
# Covers: FG-002
# CAPs:   test.image-smoke-suite, test.makefile-glob, test.size-budget
#
# Encodes the Gherkin scenarios from
# docs/stories/FG-002-python-image-smoke-suite.md. This test is a *wrapper* —
# it asserts the convention + discovery + aggregate behavior. The actual
# image-contract assertions live as independently-runnable scripts under
# each images/<dir>/tests/.
#
# Red before implementation (no images/*/tests/ dirs → section 1 fails);
# green once dirs, scripts, and `make test-images` all exist.

set -euo pipefail

IMAGE_DIR="pre-builder/python-slim-trixie"
IMAGE_REPO="pre-builder/python-slim-trixie"          # FG-004: repo name == dir name
IMAGE_TAG="3.14"                         # FG-004: version only
TESTS_DIR="images/${IMAGE_DIR}/tests"

cd "$(git rev-parse --show-toplevel)"

say() { printf '\n\033[1;36m[FG-002]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }

# -----------------------------------------------------------------------------
# Section 1 — Scenario: Smoke suite lives next to the Dockerfile
# -----------------------------------------------------------------------------
say "1. ${TESTS_DIR}/ exists with ≥ 5 executable .sh files"
test -d "${TESTS_DIR}"
exe_count=$(find "${TESTS_DIR}" -maxdepth 1 -name 'smoke_*.sh' -perm -u+x | wc -l)
if [[ "${exe_count}" -lt 5 ]]; then
  echo "  ✗ expected ≥ 5 executable smoke_*.sh files, found ${exe_count}" >&2
  exit 1
fi
pass "${exe_count} executable smoke scripts present under ${TESTS_DIR}/"

# -----------------------------------------------------------------------------
# Section 2 — Scenario: central test script runs the suite
# -----------------------------------------------------------------------------
say "2. scripts/test-images.sh ${IMAGE_DIR} runs the suite"
make build        IMAGE_DIR="${IMAGE_DIR}" >/dev/null
bash scripts/test-images.sh "${IMAGE_DIR}"
pass "test-images.sh exits 0"

# -----------------------------------------------------------------------------
# Section 3 — Scenario: each smoke script is independently runnable
# -----------------------------------------------------------------------------
say "3. each smoke script is independently runnable"
for t in "${TESTS_DIR}"/smoke_*.sh; do
  IMAGE_NAME="${IMAGE_REPO}" IMAGE_TAG="${IMAGE_TAG}" REGISTRY="forge-local" bash "${t}"
  pass "$(basename "${t}") exits 0"
done

# -----------------------------------------------------------------------------
# Section 4 — Scenario: make check runs test-images
# -----------------------------------------------------------------------------
say "4. Makefile wires test-images into make check"
if ! grep -qE '^check(-strict)?:.*test-images' Makefile; then
  echo "  ✗ 'check:' recipe does not include test-images as a prerequisite" >&2
  exit 1
fi
pass "make check (or check-strict) depends on test-images"

# -----------------------------------------------------------------------------
# Section 5 — the no-argument run reaches every smoke script on disk
# -----------------------------------------------------------------------------
# PR CI only runs scoped `test-images.sh <dir>`, so check the full discovery
# without running it. The `find` is deliberately depth-unlimited: a new nesting
# level that test-images.sh doesn't walk must fail here.
say "5. scripts/test-images.sh discovers every images/**/tests/smoke_*.sh"
on_disk=$(find images -path '*/tests/smoke_*.sh' | LC_ALL=C sort)
listed=$(bash scripts/test-images.sh --list | LC_ALL=C sort)
if ! diff <(echo "${on_disk}") <(echo "${listed}") >&2; then
  echo "  ✗ test-images.sh discovery differs from the smoke scripts on disk" >&2
  exit 1
fi
pass "all $(wc -l <<<"${listed}") smoke scripts discovered"

echo
echo "FG-002 acceptance: all sections passed."
