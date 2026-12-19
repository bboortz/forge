#!/usr/bin/env bash
#
# Covers: FG-096
# CAPs:   image.nextcloud-app-fpm-alpine arch.parasitic-upstream-runtime

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-096]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

DIR=images/nextcloud-app-fpm-alpine

# --- (1) image dir layout + shape ---
say "1. ${DIR}/ has required files + correct Dockerfile shape"
for f in Dockerfile image.yaml PROMISES.yaml scan-baseline.json sid-pins tests php-optimization.ini www.conf; do
  test -e "${DIR}/${f}" || fail "${DIR}/${f} missing"
done
grep -qE '^FROM nextcloud:35-fpm-alpine\b' "${DIR}/Dockerfile" \
  || fail "${DIR}/Dockerfile must FROM nextcloud:35-fpm-alpine literally"
grep -qE 'apk update' "${DIR}/Dockerfile" \
  || fail "${DIR}/Dockerfile must have 'apk update'"
grep -qE 'apk upgrade --no-cache' "${DIR}/Dockerfile" \
  || fail "${DIR}/Dockerfile must have 'apk upgrade --no-cache'"
grep -qE 'apk add --no-cache ffmpeg fcgi' "${DIR}/Dockerfile" \
  || fail "${DIR}/Dockerfile must have 'apk add --no-cache ffmpeg fcgi'"
grep -qE '^\s*tag:\s*"35"\s*$' "${DIR}/image.yaml" \
  || fail "${DIR}/image.yaml must declare tag: \"35\""
grep -qE '^\s*repo:\s*nextcloud-app-fpm-alpine\s*$' "${DIR}/image.yaml" \
  || fail "${DIR}/image.yaml must declare repo: nextcloud-app-fpm-alpine"
pass "layout + Dockerfile + image.yaml shape correct"

# --- (2) runtime-exemption + allowlist edits ---
say "2. _UPSTREAM_FROM_RUNTIME_EXEMPTIONS + _UPSTREAM_ALLOWLIST updated"
grep -qE '"nextcloud-app-fpm-alpine"\s*:\s*"nextcloud:35-fpm-alpine"' scripts/verify-dockerfile-conformance.py \
  || fail "verify-dockerfile-conformance.py _UPSTREAM_FROM_RUNTIME_EXEMPTIONS must contain the nextcloud-app-fpm-alpine → nextcloud:35-fpm-alpine entry"
grep -qE '"nextcloud:35-fpm-alpine"' scripts/verify-dockerfile-conformance.py \
  || fail "verify-dockerfile-conformance.py _UPSTREAM_ALLOWLIST must contain nextcloud:35-fpm-alpine"
python3 scripts/verify-dockerfile-conformance.py >/dev/null \
  || fail "verify-dockerfile-conformance failed"
pass "exemption + allowlist in place; dockerfile-conformance green"

# --- (3) verify-no-upstream-drift _EXPECTED unchanged (runtime exemption, not anchor) ---
say "3. verify-no-upstream-drift runs clean (count is a floor; FG-099 raised it to 10)"
# nextcloud:35-fpm-alpine is a runtime exemption, NOT a pre-builder anchor — it
# never bumps the counter. The absolute number is owned by the drift script +
# its FG-099-era acceptance test; here we just assert the fleet is drift-clean.
bash scripts/verify-no-upstream-drift.sh >/dev/null \
  || fail "verify-no-upstream-drift fails"
pass "drift guard green (self-validates the anchor count)"

# --- (4) build + smokes pass ---
say "4. nextcloud-app-fpm-alpine builds + all smokes pass"
bash scripts/build-image.sh nextcloud-app-fpm-alpine >/dev/null \
  || fail "scripts/build-image.sh nextcloud-app-fpm-alpine failed"
docker image inspect forge-local/nextcloud-app-fpm-alpine:35 >/dev/null 2>&1 \
  || docker image inspect forge-local/nextcloud-app-fpm-alpine:latest >/dev/null 2>&1 \
  || fail "forge-local/nextcloud-app-fpm-alpine did not materialize"
for s in "${DIR}"/tests/smoke_*.sh; do
  [[ -f "$s" ]] || continue
  bash "$s" >/dev/null || fail "smoke failed: ${s}"
done
pass "built + all smokes green"

# --- (5) upstream contract: /entrypoint.sh + /usr/src/nextcloud/version.php ---
say "5. upstream contract: /entrypoint.sh + /usr/src/nextcloud/version.php present"
docker run --rm --entrypoint=/bin/sh forge-local/nextcloud-app-fpm-alpine:35 \
  -c 'test -x /entrypoint.sh && test -r /usr/src/nextcloud/version.php' \
  || fail "/entrypoint.sh executable OR /usr/src/nextcloud/version.php readable check failed"
pass "upstream contract guaranteed"

# --- (6) dep graph: new L4 + upstream edge ---
say "6. dep graph: nextcloud-app-fpm-alpine L4 + UP_NEXTCLOUD_FPM_ALPINE anchor + edge"
_graph=$(python3 scripts/image_from_graph.py --emit=mermaid)
echo "${_graph}" | grep 'UP_NEXTCLOUD_FPM_ALPINE' >/dev/null \
  || fail "dep graph missing UP_NEXTCLOUD_FPM_ALPINE upstream node"
echo "${_graph}" | grep 'nextcloud-app-fpm-alpine' >/dev/null \
  || fail "dep graph missing nextcloud-app-fpm-alpine L4 node"
echo "${_graph}" | grep -E 'UP_NEXTCLOUD_FPM_ALPINE.*nextcloud-app-fpm-alpine' >/dev/null \
  || fail "dep graph missing UP_NEXTCLOUD_FPM_ALPINE → nextcloud-app-fpm-alpine edge"
pass "dep graph edges present"

# --- (7) CAPs documented + traceability + source-inventory sync ---
say "7. CAPs documented + traceability"
grep -q '^### image.nextcloud-app-fpm-alpine'   docs/specs/CAPABILITIES.md \
  || fail "CAPABILITIES missing ### image.nextcloud-app-fpm-alpine"
grep -q '^### arch.parasitic-upstream-runtime' docs/specs/CAPABILITIES.md \
  || fail "CAPABILITIES missing ### arch.parasitic-upstream-runtime"
# soft Also-see cross-reference on FG-095's section
grep -qE 'Also see.*image.nextcloud-app-fpm-alpine' docs/specs/CAPABILITIES.md \
  || fail "CAPABILITIES ### image.nextcloud-app-fpm missing Also-see xref to image.nextcloud-app-fpm-alpine"
bash scripts/verify-traceability.sh >/dev/null \
  || fail "traceability check failed"
python3 scripts/verify-source-inventory.py >/dev/null \
  || fail "source-inventory verify failed"
pass "CAPs registered + all structural gates green"

echo
echo "FG-096 acceptance: all sections passed."
