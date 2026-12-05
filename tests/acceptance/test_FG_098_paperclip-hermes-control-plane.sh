#!/usr/bin/env bash
#
# Covers: FG-098
# CAPs:   image.paperclip-slim image.hermes-app-trixie arch.parasitic-upstream-runtime build.from-node-source

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-098]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

PAPERCLIP=images/paperclip-slim-trixie
HERMES=images/hermes-app-trixie

# --- (1) image dir layout + Dockerfile shapes ---
say "1. both image dirs have required files + correct Dockerfile shape"
for f in Dockerfile image.yaml PROMISES.yaml scan-baseline.json sid-pins tests; do
  test -e "${PAPERCLIP}/${f}" || fail "${PAPERCLIP}/${f} missing"
  test -e "${HERMES}/${f}"    || fail "${HERMES}/${f} missing"
done
test -e "${PAPERCLIP}/EXPECTATIONS.yaml" || fail "${PAPERCLIP}/EXPECTATIONS.yaml missing"

# paperclip: from-node-source on forge-rooted builder + base
grep -qE '^FROM \$\{BUILDER_NODE_REF\} AS builder' "${PAPERCLIP}/Dockerfile" \
  || fail "paperclip must FROM \${BUILDER_NODE_REF} AS builder"
grep -qE '^FROM \$\{BASE_NODE_SLIM_REF\}' "${PAPERCLIP}/Dockerfile" \
  || fail "paperclip runtime must FROM \${BASE_NODE_SLIM_REF}"
grep -qE 'pnpm install' "${PAPERCLIP}/Dockerfile" \
  || fail "paperclip must run 'pnpm install'"
grep -qE 'rustup' "${PAPERCLIP}/Dockerfile" \
  || fail "paperclip must install a pinned rustup toolchain (native Runner, RK-RUST)"
grep -qE 'paperclipai/paperclip' "${PAPERCLIP}/Dockerfile" \
  || fail "paperclip must clone paperclipai/paperclip"
grep -qE '^\s*tag:\s*"latest"\s*$' "${PAPERCLIP}/image.yaml" \
  || fail "paperclip image.yaml must declare tag: \"latest\""

# hermes: parasitic literal FROM + apt-upgrade overlay
grep -qE '^FROM nousresearch/hermes-agent:v2026\.8\.13\b' "${HERMES}/Dockerfile" \
  || fail "hermes must FROM nousresearch/hermes-agent:v2026.8.13 literally"
grep -qE 'apt-get -y --no-install-recommends upgrade' "${HERMES}/Dockerfile" \
  || fail "hermes must apt-get upgrade"
grep -qE '^\s*tag:\s*"2026\.8\.13"\s*$' "${HERMES}/image.yaml" \
  || fail "hermes image.yaml must declare tag: \"2026.8.13\""
grep -qE '^\s*repo:\s*hermes-app-trixie\s*$' "${HERMES}/image.yaml" \
  || fail "hermes image.yaml must declare repo: hermes-app-trixie"
pass "layout + Dockerfile + image.yaml shapes correct"

# --- (2) hermes runtime-exemption + allowlist edits + conformance ---
say "2. hermes-app-trixie in _UPSTREAM_FROM_RUNTIME_EXEMPTIONS + _UPSTREAM_ALLOWLIST"
grep -qE '"hermes-app-trixie"\s*:\s*"nousresearch/hermes-agent:v2026\.8\.13"' scripts/verify-dockerfile-conformance.py \
  || fail "conformance _UPSTREAM_FROM_RUNTIME_EXEMPTIONS must contain hermes-app-trixie → nousresearch/hermes-agent:v2026.8.13"
grep -qE '"nousresearch/hermes-agent:v2026\.8\.13"' scripts/verify-dockerfile-conformance.py \
  || fail "conformance _UPSTREAM_ALLOWLIST must contain nousresearch/hermes-agent:v2026.8.13"
python3 scripts/verify-dockerfile-conformance.py >/dev/null \
  || fail "verify-dockerfile-conformance failed"
pass "exemption + allowlist in place; dockerfile-conformance green"

# --- (3) verify-no-upstream-drift _EXPECTED unchanged (runtime exemption, not anchor) ---
say "3. verify-no-upstream-drift _EXPECTED=9 unchanged"
grep -qE '^_EXPECTED=9$' scripts/verify-no-upstream-drift.sh \
  || fail "verify-no-upstream-drift _EXPECTED must still be 9 (parasitic runtime exemption, not a pre-builder anchor)"
bash scripts/verify-no-upstream-drift.sh >/dev/null \
  || fail "verify-no-upstream-drift fails"
pass "drift guard still at 9 (parasitic exemption doesn't bump the counter)"

# --- (4) paperclip L0.1 source inventory ---
say "4. paperclipai/paperclip registered as an L0.1 upstream source"
grep -qE '"github.com/paperclipai/paperclip"\s*:\s*\[' scripts/_upstream_sources.py \
  || fail "_upstream_sources.py must register github.com/paperclipai/paperclip → [paperclip-slim-trixie]"
python3 scripts/verify-source-inventory.py >/dev/null \
  || fail "verify-source-inventory failed (paperclip source ↔ Dockerfile sync)"
pass "source inventory in sync"

# --- (5) dep graph: hermes upstream node + edge; paperclip L0.1 source + edge ---
say "5. dep graph nodes + edges"
_graph=$(python3 scripts/image_from_graph.py --emit=mermaid)
echo "${_graph}" | grep -q 'UP_HERMES_AGENT' \
  || fail "dep graph missing UP_HERMES_AGENT upstream node"
echo "${_graph}" | grep -q 'hermes-app-trixie' \
  || fail "dep graph missing hermes-app-trixie L4 node"
echo "${_graph}" | grep -qE 'UP_HERMES_AGENT.*hermes-app-trixie' \
  || fail "dep graph missing UP_HERMES_AGENT → hermes-app-trixie edge"
echo "${_graph}" | grep -q 'paperclip-slim-trixie' \
  || fail "dep graph missing paperclip-slim-trixie node"
pass "dep graph edges present"

# --- (6) CAPs documented + traceability ---
say "6. CAPs documented + traceability"
for cap in 'image.paperclip-slim' 'image.hermes-app-trixie' 'arch.parasitic-upstream-runtime' 'build.from-node-source'; do
  grep -q "^### ${cap}\$" docs/specs/CAPABILITIES.md || fail "CAPABILITIES missing ### ${cap}"
done
bash scripts/verify-traceability.sh >/dev/null \
  || fail "traceability check failed"
pass "CAPs registered + traceability green"

# --- heavy sections (build/scan/verify/serve). Set FG098_SKIP_BUILD=1 to skip. ---
if [[ "${FG098_SKIP_BUILD:-0}" == "1" ]]; then
  echo
  echo "FG-098 acceptance: structural sections passed (build/smoke/serve skipped via FG098_SKIP_BUILD=1)."
  exit 0
fi

# --- (7) both images build + smokes pass ---
say "7. paperclip-slim-trixie + hermes-app-trixie build + all smokes pass"
for img in paperclip-slim-trixie hermes-app-trixie; do
  bash scripts/build-image.sh "${img}" >/dev/null \
    || fail "scripts/build-image.sh ${img} failed"
  for s in "images/${img}"/tests/smoke_*.sh; do
    [[ -f "$s" ]] || continue
    bash "$s" >/dev/null || fail "smoke failed: ${s}"
  done
done
pass "both built + all smokes green"

# --- (8) attestation triple: scan + sign + verify both local digests ---
say "8. scan + sign-local + verify both images"
for img in paperclip-slim-trixie hermes-app-trixie; do
  make scan        IMAGE_DIR="${img}" >/dev/null || fail "make scan ${img} failed"
  make sign-local  IMAGE_DIR="${img}" >/dev/null || fail "make sign-local ${img} failed"
  make verify      IMAGE_DIR="${img}" >/dev/null || fail "make verify ${img} failed"
done
pass "grype scan + syft SBOM + cosign sign/verify green for both"

# --- (9) Paperclip reaches the reused forge Postgres (integration) ---
say "9. paperclip-slim-trixie connects to postgres-slim-trixie:18 + serves :3100"
NET="fg098-net-$$"
PG="fg098-pg-$$"
PC="fg098-pc-$$"
cleanup9() {
  docker rm -f "${PC}" "${PG}" >/dev/null 2>&1 || true
  docker network rm "${NET}" >/dev/null 2>&1 || true
}
trap cleanup9 EXIT
docker network create "${NET}" >/dev/null
docker run -d --name "${PG}" --network "${NET}" \
  -e POSTGRES_USER=paperclip -e POSTGRES_PASSWORD=pw -e POSTGRES_DB=paperclip \
  forge-local/postgres-slim-trixie:18 >/dev/null 2>&1 \
  || fail "could not start postgres-slim-trixie:18 (build it first: scripts/build-image.sh postgres-slim-trixie)"
# give postgres a moment to accept connections
sleep 8
docker run -d --name "${PC}" --network "${NET}" -p 0:3100 \
  -e "DATABASE_URL=postgres://paperclip:pw@${PG}:5432/paperclip" \
  -e BETTER_AUTH_SECRET=smoke -e PAPERCLIP_AGENT_JWT_SECRET=smoke \
  -e PAPERCLIP_PUBLIC_URL=http://localhost:3100 \
  forge-local/paperclip-slim-trixie:latest >/dev/null \
  || fail "paperclip container failed to start"
HP=$(docker port "${PC}" 3100/tcp | head -1 | awk -F: '{print $NF}')
deadline=$(( $(date +%s) + 40 ))
ok=0
while (( $(date +%s) < deadline )); do
  if curl -sf -o /dev/null "http://localhost:${HP}/"; then ok=1; break; fi
  sleep 1
done
[[ "${ok}" == "1" ]] || { docker logs "${PC}" 2>&1 | tail -30 >&2; fail "paperclip did not serve :3100 against forge Postgres"; }
pass "paperclip serves :3100 backed by forge postgres-slim-trixie:18"

echo
echo "FG-098 acceptance: all sections passed."
