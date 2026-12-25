#!/usr/bin/env bash
#
# Covers: FG-109
# CAPs:   docs.claude-context-on-demand, docs.verify-claude-context
#
# Validates FG-109: CLAUDE.md imports only the core memory/ files, every other
# memory/ file stays reachable through its "Read on demand" table and a
# path-scoped .claude/rules/ pointer, and scripts/verify-claude-context.py
# (wired into test-fast) keeps it that way.
# Offline: reads committed files; broken variants run in throwaway git repos.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-109]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

GATE="${PWD}/scripts/verify-claude-context.py"
TMP=$(mktemp -d)
trap 'rm -rf "${TMP}"' EXIT

# -----------------------------------------------------------------------------
say "1. the gate passes on this repo, within the launch budget"
[[ -x "${GATE}" ]] || fail "scripts/verify-claude-context.py missing or not executable"
out=$("${GATE}" 2>&1) || fail "gate is red on HEAD: ${out}"
pass "${out}"

# -----------------------------------------------------------------------------
say "2. opening a file points at the memory it depends on"
# <path>  <memory files its rules must name>
while read -r path want; do
  [[ -e "${path}" ]] || fail "${path} no longer exists; update this table"
  got=$("${GATE}" --for "${path}")
  for m in ${want}; do
    grep -qxF "memory/${m}.md" <<<"${got}" || fail "${path}: no rule points at memory/${m}.md (got: ${got:-none})"
  done
  pass "${path} → ${want}"
done <<'TABLE'
images/nginx-scratch-trixie/Dockerfile docker-standard scratch-closures design-decisions
images/base/scratch-trixie/Dockerfile docker-standard scratch-closures
images/uptime-kuma-slim-trixie/scan-baseline.json supply-chain
images/uptime-kuma-slim-trixie/PROMISES.yaml supply-chain
.github/workflows/build.yml supply-chain
Makefile supply-chain
scripts/scan-regression.py supply-chain
scripts/check-upstream-versions.py supply-chain
scripts/install-tool-from-docker.sh supply-chain
scripts/verify-no-stale-cosign-identity.sh supply-chain
docs/specs/version-audit.md supply-chain
scripts/verify-dockerfile-conformance.py design-decisions
scripts/verify-no-upstream-drift.sh design-decisions
scripts/discover-images.sh design-decisions
scripts/image_from_graph.py design-decisions
docs/specs/tier-layering-model.md design-decisions
scripts/build-image.sh docker-standard scratch-closures
scripts/smoke-server.sh scratch-closures
TABLE

# -----------------------------------------------------------------------------
say "3. the gate fires on each kind of drift"
# fixture: a minimal healthy repo in ${R}
fixture() {
  R="${TMP}/repo"
  rm -rf "${R}"
  mkdir -p "${R}/memory" "${R}/.claude/rules" "${R}/src"
  git init -q "${R}"
  # shellcheck disable=SC2016  # literal backticks
  printf '@memory/core.md\n\n| `memory/extra.md` | edit src |\n' > "${R}/CLAUDE.md"
  echo core > "${R}/memory/core.md"
  echo extra > "${R}/memory/extra.md"
  echo x > "${R}/src/a.txt"
  # shellcheck disable=SC2016
  printf -- '---\npaths:\n  - "src/**"\n---\n\nRead `memory/extra.md` first.\n' > "${R}/.claude/rules/src.md"
}
run_gate() {
  git -C "${R}" add -A
  set +e
  out=$(cd "${R}" && "${GATE}" 2>&1)
  rc=$?
  set -e
}
expect_red() {
  run_gate
  [[ ${rc} -eq 1 ]] || fail "$1: expected exit 1, got ${rc}: ${out}"
  grep -qF -- "$2" <<<"${out}" || fail "$1: message lacks '$2': ${out}"
  pass "$1"
}
fixture; run_gate
[[ ${rc} -eq 0 ]] || fail "healthy fixture is red: ${out}"
pass "healthy fixture is green"

fixture; head -c 30000 /dev/zero | tr '\0' 'x' > "${R}/memory/core.md"
expect_red "launch context over budget" "budget"
fixture; echo '@memory/extra.md' >> "${R}/memory/core.md"
head -c 30000 /dev/zero | tr '\0' 'x' >> "${R}/memory/extra.md"
expect_red "over budget through a nested import" "budget"
fixture; echo '@memory/gone.md' >> "${R}/CLAUDE.md"
expect_red "import of a missing file" "memory/gone.md"
fixture; echo new > "${R}/memory/new.md"
expect_red "memory file nobody points at" "memory/new.md"
fixture; echo '@memory/core.md' > "${R}/CLAUDE.md"
expect_red "memory file missing from the CLAUDE.md table" "memory/extra.md"
fixture; rm "${R}/.claude/rules/src.md"
expect_red "memory file without a rule" "memory/extra.md"
fixture; git -C "${R}" rm -q --cached memory/extra.md 2>/dev/null || true; rm "${R}/memory/extra.md"
expect_red "rule pointing at a deleted file" "memory/extra.md"
fixture; sed -i 's|src/\*\*|gone/**|' "${R}/.claude/rules/src.md"
expect_red "glob that matches no tracked file" "gone/**"
fixture; sed -i '/^paths:/,/src/d' "${R}/.claude/rules/src.md"
expect_red "rule without paths loads at launch" "paths"

fixture
# shellcheck disable=SC2016
printf '\nMention `@memory/gone.md` in code.\n```\n@memory/gone.md\n```\n' >> "${R}/CLAUDE.md"
run_gate
[[ ${rc} -eq 0 ]] || fail "import in a code span or fence treated as real: ${out}"
pass "@paths in code spans and fences are ignored"

# -----------------------------------------------------------------------------
say "4. the gate is wired into test-fast"
grep -qE '^test-fast:.*verify-claude-context' Makefile \
  || fail "test-fast doesn't depend on verify-claude-context"
grep -qF 'scripts/verify-claude-context.py' <<<"$(make -n verify-claude-context)" \
  || fail "make verify-claude-context doesn't run the script"
pass "test-fast → verify-claude-context"

echo
echo "FG-109 acceptance: all sections passed."
