#!/usr/bin/env bash
#
# Covers: FG-099
# CAPs:   build.rust-slim-base build.shared-rust-builder arch.language-family-image-pair

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-099a]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

PRE=images/pre-builder/rust-slim-trixie
BLD=images/builder/rust-trixie

# --- (1) dirs + shapes ---
say "1. rust family dirs + Dockerfile shapes"
for f in Dockerfile image.yaml PROMISES.yaml scan-baseline.json tests; do
  test -e "${PRE}/${f}" || fail "${PRE}/${f} missing"
  test -e "${BLD}/${f}" || fail "${BLD}/${f} missing"
done
grep -qE '^FROM rust:1-slim-trixie\b' "${PRE}/Dockerfile" \
  || fail "pre-builder must FROM rust:1-slim-trixie literally"
grep -qE '^FROM \$\{RUST_SLIM_REF\}' "${BLD}/Dockerfile" \
  || fail "builder/rust-trixie must FROM \${RUST_SLIM_REF} (dogfood, Rule 7)"
pass "layout + Dockerfile shapes correct"

# --- (2) conformance + drift _EXPECTED=10 ---
say "2. conformance + drift anchor (rust is the 10th pre-builder upstream)"
grep -qE '"pre-builder/rust-slim-trixie"' scripts/verify-dockerfile-conformance.py \
  || fail "conformance _PRE_BUILDERS must contain pre-builder/rust-slim-trixie"
grep -qE '"builder/rust-trixie"' scripts/verify-dockerfile-conformance.py \
  || fail "conformance _FORGE_BUILDERS must contain builder/rust-trixie"
python3 scripts/verify-dockerfile-conformance.py >/dev/null || fail "dockerfile-conformance failed"
grep -qE '^_EXPECTED=10$' scripts/verify-no-upstream-drift.sh \
  || fail "verify-no-upstream-drift _EXPECTED must be 10 (rust:1-slim-trixie anchor added)"
bash scripts/verify-no-upstream-drift.sh >/dev/null || fail "verify-no-upstream-drift fails"
pass "conformance green; drift guard at 10"

# --- (3) dep graph: UP_RUST + rust family nodes + edge ---
say "3. dep graph UP_RUST → rust-slim-trixie → rust-trixie"
_graph=$(python3 scripts/image_from_graph.py --emit=mermaid)
echo "${_graph}" | grep 'UP_RUST' >/dev/null || fail "dep graph missing UP_RUST node"
echo "${_graph}" | grep 'rust-slim-trixie' >/dev/null || fail "dep graph missing rust-slim-trixie node"
echo "${_graph}" | grep 'rust-trixie' >/dev/null || fail "dep graph missing builder rust-trixie node"
pass "dep graph nodes present"

# --- (4) CAPs + traceability ---
say "4. CAPs documented + traceability"
for cap in 'build.rust-slim-base' 'build.shared-rust-builder'; do
  grep -q "^### ${cap}\$" docs/specs/CAPABILITIES.md || fail "CAPABILITIES missing ### ${cap}"
done
bash scripts/verify-traceability.sh >/dev/null || fail "traceability check failed"
pass "CAPs registered + traceability green"

# --- heavy: build + smokes. Set FG099_SKIP_BUILD=1 to skip. ---
if [[ "${FG099_SKIP_BUILD:-0}" == "1" ]]; then
  echo; echo "FG-099a: structural sections passed (build/smoke skipped)."; exit 0
fi

# --- (5) rust family builds + smokes ---
say "5. rust pre-builder + builder build + all smokes pass"
bash scripts/build-image.sh pre-builder/rust-slim-trixie >/dev/null || fail "build pre-builder/rust-slim-trixie failed"
bash scripts/build-image.sh builder/rust-trixie >/dev/null || fail "build builder/rust-trixie failed"
for s in "${PRE}"/tests/smoke_*.sh "${BLD}"/tests/smoke_*.sh; do
  [[ -f "$s" ]] || continue
  bash "$s" >/dev/null || fail "smoke failed: ${s}"
done
pass "rust family built + all smokes green (cargo 1.x + syft + native-link toolchain)"

echo
echo "FG-099a acceptance: all sections passed."
