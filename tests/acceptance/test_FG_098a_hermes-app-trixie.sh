#!/usr/bin/env bash
#
# Covers: FG-098
# CAPs:   image.hermes-app-trixie arch.parasitic-upstream-runtime
#
# FG-098 split into two cells (098a hermes / 098b paperclip) so each fits the
# acceptance-matrix per-cell timeout — paperclip's cold from-source build is
# too heavy to share a cell with hermes (same rationale as FG-046a/FG-048b).
# This cell: the parasitic Hermes image (fast — 1.4 GB pull + apt-upgrade).

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-098a]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

HERMES=images/hermes-app-trixie

# --- (1) image dir layout + parasitic Dockerfile shape ---
say "1. hermes-app-trixie dir + parasitic Dockerfile shape"
for f in Dockerfile image.yaml PROMISES.yaml scan-baseline.json sid-pins tests; do
  test -e "${HERMES}/${f}" || fail "${HERMES}/${f} missing"
done
grep -qE '^FROM nousresearch/hermes-agent:v2026\.8\.13\b' "${HERMES}/Dockerfile" \
  || fail "hermes must FROM nousresearch/hermes-agent:v2026.8.13 literally"
grep -qE 'apt-get -y --no-install-recommends upgrade' "${HERMES}/Dockerfile" \
  || fail "hermes must apt-get upgrade"
grep -qE '^\s*tag:\s*"2026\.8\.13"\s*$' "${HERMES}/image.yaml" \
  || fail "hermes image.yaml must declare tag: \"2026.8.13\""
grep -qE '^\s*repo:\s*hermes-app-trixie\s*$' "${HERMES}/image.yaml" \
  || fail "hermes image.yaml must declare repo: hermes-app-trixie"
pass "layout + Dockerfile + image.yaml shape correct"

# --- (2) runtime-exemption + allowlist edits + conformance ---
say "2. hermes-app-trixie in _UPSTREAM_FROM_RUNTIME_EXEMPTIONS + _UPSTREAM_ALLOWLIST"
grep -qE '"hermes-app-trixie"\s*:\s*"nousresearch/hermes-agent:v2026\.8\.13"' scripts/verify-dockerfile-conformance.py \
  || fail "conformance _UPSTREAM_FROM_RUNTIME_EXEMPTIONS must contain hermes-app-trixie → nousresearch/hermes-agent:v2026.8.13"
grep -qE '"nousresearch/hermes-agent:v2026\.8\.13"' scripts/verify-dockerfile-conformance.py \
  || fail "conformance _UPSTREAM_ALLOWLIST must contain nousresearch/hermes-agent:v2026.8.13"
python3 scripts/verify-dockerfile-conformance.py >/dev/null \
  || fail "verify-dockerfile-conformance failed"
pass "exemption + allowlist in place; dockerfile-conformance green"

# --- (3) verify-no-upstream-drift _EXPECTED unchanged (runtime exemption, not anchor) ---
say "3. verify-no-upstream-drift runs clean (count is a floor; FG-099 raised it to 10)"
# nousresearch/hermes-agent is a parasitic runtime exemption, NOT a pre-builder
# anchor — it never bumps the counter. The absolute number is owned by the drift
# script + the FG-099 acceptance test; here we just assert the fleet is clean.
bash scripts/verify-no-upstream-drift.sh >/dev/null \
  || fail "verify-no-upstream-drift fails"
pass "drift guard green (self-validates the anchor count)"

# --- (4) dep graph: hermes upstream node + edge ---
say "4. dep graph UP_HERMES_AGENT node + edge"
_graph=$(python3 scripts/image_from_graph.py --emit=mermaid)
echo "${_graph}" | grep -q 'UP_HERMES_AGENT' \
  || fail "dep graph missing UP_HERMES_AGENT upstream node"
echo "${_graph}" | grep -qE 'UP_HERMES_AGENT.*hermes-app-trixie' \
  || fail "dep graph missing UP_HERMES_AGENT → hermes-app-trixie edge"
pass "dep graph edge present"

# --- (5) CAPs documented + traceability ---
say "5. CAPs documented + traceability"
for cap in 'image.hermes-app-trixie' 'arch.parasitic-upstream-runtime'; do
  grep -q "^### ${cap}\$" docs/specs/CAPABILITIES.md || fail "CAPABILITIES missing ### ${cap}"
done
bash scripts/verify-traceability.sh >/dev/null || fail "traceability check failed"
pass "CAPs registered + traceability green"

# --- heavy section (build + smokes). Set FG098_SKIP_BUILD=1 to skip. ---
if [[ "${FG098_SKIP_BUILD:-0}" == "1" ]]; then
  echo; echo "FG-098a: structural sections passed (build/smoke skipped via FG098_SKIP_BUILD=1)."; exit 0
fi

# --- (6) hermes builds + all smokes pass ---
say "6. hermes-app-trixie builds + all smokes pass"
bash scripts/build-image.sh hermes-app-trixie >/dev/null \
  || fail "scripts/build-image.sh hermes-app-trixie failed"
for s in "${HERMES}"/tests/smoke_*.sh; do
  [[ -f "$s" ]] || continue
  bash "$s" >/dev/null || fail "smoke failed: ${s}"
done
pass "built + all smokes green (incl. gateway /v1/models 200 on disposable state)"

echo
echo "FG-098a acceptance: all sections passed."
