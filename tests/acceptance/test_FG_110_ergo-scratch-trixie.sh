#!/usr/bin/env bash
#
# Covers: FG-110
# CAPs:   image.ergo-serves-irc, build.from-go-source, image.hc-embedded, image.no-shell

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-110]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

dir=images/ergo-scratch-trixie

say "1. ${dir}/ has the required layout"
for f in Dockerfile image.yaml PROMISES.yaml EXPECTATIONS.yaml scan-baseline.json sid-pins tests; do
  test -e "${dir}/${f}" || fail "${dir}/${f} missing"
done
pass "layout complete"

say "2. The Ergo release is pinned, tagged and tracked"
pin=$(sed -n 's/^ARG ERGO_VERSION=v//p' "${dir}/Dockerfile" | head -1)
[[ "${pin}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "ERGO_VERSION is not an exact release: '${pin}'"
tag=$(awk '/^tag:/ {gsub(/"/, "", $2); print $2; exit}' "${dir}/image.yaml")
[[ "${tag}" == "${pin%.*}" ]] || fail "image.yaml tag ${tag} does not match ERGO_VERSION ${pin}"
python3 scripts/check-upstream-versions.py --list | grep -E "^ *ergo .*${pin//./\\.}" >/dev/null \
  || fail "check-upstream-versions.py does not track ergo ${pin}"
grep -q '"github.com/ergochat/ergo"' scripts/_upstream_sources.py \
  || fail "github.com/ergochat/ergo not in the L0.1 inventory"
pass "v${pin} → :${tag}, tracked by the weekly version audit"

say "3. ergo-scratch-trixie:${tag} builds from source onto scratch"
grep -qE '^FROM \$\{BUILDER_GO_REF\} AS builder' "${dir}/Dockerfile" || fail "not built on builder/go-trixie"
grep -qE '^FROM scratch AS runtime' "${dir}/Dockerfile" || fail "runtime is not FROM scratch"
bash scripts/build-image.sh ergo-scratch-trixie >/dev/null || fail "build failed"
docker image inspect "forge-local/ergo-scratch-trixie:${tag}" >/dev/null || fail "image did not materialize"
pass "built"

say "4. Smoke suite"
for s in "${dir}"/tests/smoke_*.sh; do
  bash "${s}" || fail "smoke failed: ${s}"
done
pass "all smokes green"

say "5. No CRITICAL beyond the committed baseline"
python3 scripts/scan-regression.py ergo-scratch-trixie || fail "scan regression"
pass "scan gate green"

echo
echo "FG-110 acceptance: all sections passed."
