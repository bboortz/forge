#!/usr/bin/env bash
#
# Covers: FG-095
# CAPs:   arch.php-fpm-pre-builder image.php-fpm-foundation image.nextcloud-app-fpm

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-095]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

PRE=images/pre-builder/php-fpm-trixie
APP=images/nextcloud-app-fpm-trixie

# --- (1) pre-builder image dir layout ---
say "1. ${PRE}/ has required files"
for f in Dockerfile image.yaml PROMISES.yaml scan-baseline.json sid-pins tests; do
  test -e "${PRE}/${f}" || fail "${PRE}/${f} missing"
done
grep -qE '^FROM php:8\.3-fpm-trixie\b' "${PRE}/Dockerfile" \
  || fail "${PRE}/Dockerfile must FROM php:8.3-fpm-trixie literally (drift-guard anchor)"
grep -qE 'apt-get[[:space:]].*upgrade' "${PRE}/Dockerfile" \
  || fail "${PRE}/Dockerfile must apt-upgrade"
grep -qE 'ca-certificates' "${PRE}/Dockerfile" \
  || fail "${PRE}/Dockerfile must install ca-certificates"
grep -qE 'dumb-init' "${PRE}/Dockerfile" \
  || fail "${PRE}/Dockerfile must install dumb-init"
pass "pre-builder layout + shape correct"

# --- (2) nextcloud-app image dir layout ---
say "2. ${APP}/ has required files"
for f in Dockerfile image.yaml PROMISES.yaml scan-baseline.json sid-pins tests; do
  test -e "${APP}/${f}" || fail "${APP}/${f} missing"
done
grep -qE 'FROM \$\{PHP_FPM_REF\}' "${APP}/Dockerfile" \
  || fail "${APP}/Dockerfile must FROM \${PHP_FPM_REF} (forge pre-builder)"
grep -qE '^\s*-\s*pre-builder/php-fpm-trixie\s*$' "${APP}/image.yaml" \
  || fail "${APP}/image.yaml must declare depends_on: pre-builder/php-fpm-trixie"
grep -qE 'NEXTCLOUD_MAJOR=35' "${APP}/Dockerfile" \
  || fail "${APP}/Dockerfile must pin ARG NEXTCLOUD_MAJOR=35"
grep -qE 'ARG NEXTCLOUD_VERSION=""' "${APP}/Dockerfile" \
  || fail "${APP}/Dockerfile must declare ARG NEXTCLOUD_VERSION=\"\" (empty-default build-time-resolved)"
grep -qE 'ARG NEXTCLOUD_SHA256=""' "${APP}/Dockerfile" \
  || fail "${APP}/Dockerfile must declare ARG NEXTCLOUD_SHA256=\"\" (empty-default build-time-resolved)"
grep -qE 'sha256sum' "${APP}/Dockerfile" \
  || fail "${APP}/Dockerfile must verify tarball via sha256sum"
pass "nextcloud-app layout + shape correct"

# --- (3) L0.1 source inventory registered ---
say "3. L0.1 source inventory registered"
grep -q 'download.nextcloud.com/server/releases' scripts/_upstream_sources.py \
  || fail "scripts/_upstream_sources.py missing download.nextcloud.com/server/releases entry"
grep -q 'nextcloud-app-fpm-trixie' scripts/_upstream_sources.py \
  || fail "scripts/_upstream_sources.py missing nextcloud-app-fpm-trixie consumer entry"
pass "L0.1 registered"

# --- (4) both images build + smokes pass ---
say "4. pre-builder + nextcloud-app build + smokes pass"
bash scripts/build-image.sh pre-builder/php-fpm-trixie >/dev/null \
  || fail "scripts/build-image.sh pre-builder/php-fpm-trixie failed"
docker image inspect "forge-local/pre-builder/php-fpm-trixie:0.1" >/dev/null 2>&1 \
  || docker image inspect "forge-local/pre-builder/php-fpm-trixie:latest" >/dev/null 2>&1 \
  || fail "forge-local/pre-builder/php-fpm-trixie:latest did not materialize"
bash scripts/build-image.sh nextcloud-app-fpm-trixie >/dev/null \
  || fail "scripts/build-image.sh nextcloud-app-fpm-trixie failed"
docker image inspect forge-local/nextcloud-app-fpm-trixie:35 >/dev/null 2>&1 \
  || docker image inspect forge-local/nextcloud-app-fpm-trixie:latest >/dev/null 2>&1 \
  || fail "forge-local/nextcloud-app-fpm-trixie did not materialize"
for s in "${PRE}"/tests/smoke_*.sh "${APP}"/tests/smoke_*.sh; do
  [[ -f "$s" ]] || continue
  bash "$s" >/dev/null || fail "smoke failed: ${s}"
done
pass "built + all smokes green"

# --- (5) verify-no-upstream-drift count moved 8 → 9 (floor; future FGs may raise it) ---
say "5. verify-no-upstream-drift _EXPECTED ≥ 9 (bumped from 8 at FG-095)"
_actual=$(awk -F= '/^_EXPECTED=/ {print $2; exit}' scripts/verify-no-upstream-drift.sh)
[[ "${_actual}" -ge 9 ]] \
  || fail "verify-no-upstream-drift _EXPECTED must be >= 9 (got: ${_actual})"
grep -q "php:8\\\\.3-fpm-trixie" scripts/verify-no-upstream-drift.sh \
  || fail "scripts/verify-no-upstream-drift.sh _UPSTREAM_ANCHORS must include 'php:8\\\\.3-fpm-trixie'"
bash scripts/verify-no-upstream-drift.sh >/dev/null \
  || fail "verify-no-upstream-drift fails"
pass "drift guard green at _EXPECTED=${_actual} (≥ 9)"

# --- (6) dep graph includes both nodes + L0.1 edge ---
say "6. dep graph: pre-builder/php-fpm-trixie L1 + nextcloud-app-fpm-trixie L4 + L0.1 source edge"
_graph=$(python3 scripts/image_from_graph.py --emit=mermaid)
echo "${_graph}" | grep 'pre-builder/php-fpm-trixie' >/dev/null \
  || fail "dep graph missing pre-builder/php-fpm-trixie L1 node"
echo "${_graph}" | grep 'nextcloud-app-fpm-trixie' >/dev/null \
  || fail "dep graph missing nextcloud-app-fpm-trixie L4 node"
echo "${_graph}" | grep -E 'SRC_DOWNLOAD_NEXTCLOUD_COM.*nextcloud-app-fpm-trixie' >/dev/null \
  || fail "dep graph missing L0.1 download.nextcloud.com → nextcloud-app-fpm-trixie edge"
pass "dep graph edges present"

# --- (7) CAPs + traceability + source-inventory sync ---
say "7. CAPs documented + traceability + source-inventory sync"
grep -q '^### arch.php-fpm-pre-builder'       docs/specs/CAPABILITIES.md \
  || fail "CAPABILITIES missing ### arch.php-fpm-pre-builder"
grep -q '^### image.php-fpm-foundation'       docs/specs/CAPABILITIES.md \
  || fail "CAPABILITIES missing ### image.php-fpm-foundation"
grep -q '^### image.nextcloud-app-fpm'        docs/specs/CAPABILITIES.md \
  || fail "CAPABILITIES missing ### image.nextcloud-app-fpm"
bash scripts/verify-traceability.sh >/dev/null \
  || fail "traceability check failed"
python3 scripts/verify-source-inventory.py >/dev/null \
  || fail "source-inventory verify failed"
python3 scripts/verify-dockerfile-conformance.py >/dev/null \
  || fail "dockerfile-conformance verify failed"
pass "CAPs registered + all structural gates green"

echo
echo "FG-095 acceptance: all sections passed."
