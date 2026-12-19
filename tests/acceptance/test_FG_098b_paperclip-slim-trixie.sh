#!/usr/bin/env bash
#
# Covers: FG-098
# CAPs:   image.paperclip-slim build.from-node-source
#
# FG-098 split into two cells (098a hermes / 098b paperclip). This cell: the
# Paperclip from-source build (pnpm/Turbo monorepo + Rust Runner compile) + the
# postgres-backed serve. Cold build is ~15-20 min, so discover-tests.sh gives
# this fg_id a 30-min matrix cell (vs the default 15) — same per-cell-budget
# rationale as the heavy FG-040/FG-048b from-source cells.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-098b]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

PAPERCLIP=images/paperclip-slim-trixie

# --- (1) image dir layout + from-node-source Dockerfile shape ---
say "1. paperclip-slim-trixie dir + from-node-source Dockerfile shape"
for f in Dockerfile image.yaml PROMISES.yaml EXPECTATIONS.yaml scan-baseline.json sid-pins tests; do
  test -e "${PAPERCLIP}/${f}" || fail "${PAPERCLIP}/${f} missing"
done
grep -qE '^FROM \$\{BUILDER_NODE_REF\} AS builder' "${PAPERCLIP}/Dockerfile" \
  || fail "paperclip must FROM \${BUILDER_NODE_REF} AS builder"
grep -qE '^FROM \$\{BASE_NODE_SLIM_REF\}' "${PAPERCLIP}/Dockerfile" \
  || fail "paperclip runtime must FROM \${BASE_NODE_SLIM_REF}"
grep -qE 'pnpm install' "${PAPERCLIP}/Dockerfile" || fail "paperclip must run 'pnpm install'"
grep -qE 'rustup' "${PAPERCLIP}/Dockerfile" \
  || fail "paperclip must install a pinned rustup toolchain (native Runner, RK-RUST)"
grep -qE 'paperclipai/paperclip' "${PAPERCLIP}/Dockerfile" \
  || fail "paperclip must clone paperclipai/paperclip"
grep -qE '^\s*tag:\s*"latest"\s*$' "${PAPERCLIP}/image.yaml" \
  || fail "paperclip image.yaml must declare tag: \"latest\""
pass "layout + Dockerfile + image.yaml shape correct"

# --- (2) paperclip L0.1 source inventory ---
say "2. paperclipai/paperclip registered as an L0.1 upstream source"
grep -qE '"github.com/paperclipai/paperclip"\s*:\s*\[' scripts/_upstream_sources.py \
  || fail "_upstream_sources.py must register github.com/paperclipai/paperclip → [paperclip-slim-trixie]"
python3 scripts/verify-source-inventory.py >/dev/null \
  || fail "verify-source-inventory failed"
pass "source inventory in sync"

# --- (3) dep graph: paperclip node ---
say "3. dep graph paperclip-slim-trixie node"
python3 scripts/image_from_graph.py --emit=mermaid | grep 'paperclip-slim-trixie' >/dev/null \
  || fail "dep graph missing paperclip-slim-trixie node"
pass "dep graph node present"

# --- (4) CAPs documented + traceability ---
say "4. CAPs documented + traceability"
for cap in 'image.paperclip-slim' 'build.from-node-source'; do
  grep -q "^### ${cap}\$" docs/specs/CAPABILITIES.md || fail "CAPABILITIES missing ### ${cap}"
done
bash scripts/verify-traceability.sh >/dev/null || fail "traceability check failed"
pass "CAPs registered + traceability green"

# --- heavy sections (build + smokes + serve). Set FG098_SKIP_BUILD=1 to skip. ---
if [[ "${FG098_SKIP_BUILD:-0}" == "1" ]]; then
  echo; echo "FG-098b: structural sections passed (build/smoke/serve skipped via FG098_SKIP_BUILD=1)."; exit 0
fi

# --- (5) paperclip builds + all smokes pass ---
say "5. paperclip-slim-trixie builds + all smokes pass"
BUILD_LOG="$(mktemp)"
bash scripts/build-image.sh paperclip-slim-trixie >"${BUILD_LOG}" 2>&1 \
  || { tail -n 40 "${BUILD_LOG}" >&2; fail "scripts/build-image.sh paperclip-slim-trixie failed"; }
rm -f "${BUILD_LOG}"
for s in "${PAPERCLIP}"/tests/smoke_*.sh; do
  [[ -f "$s" ]] || continue
  bash "$s" >/dev/null || fail "smoke failed: ${s}"
done
pass "built + all smokes green"

# --- (6) Paperclip reaches the reused forge Postgres + serves :3100 ---
say "6. paperclip connects to postgres-slim-trixie:18 + serves :3100"
NET="fg098b-net-$$"; PG="fg098b-pg-$$"; PC="fg098b-pc-$$"
cleanup6() {
  docker rm -f "${PC}" "${PG}" >/dev/null 2>&1 || true
  docker network rm "${NET}" >/dev/null 2>&1 || true
}
trap cleanup6 EXIT
docker network create "${NET}" >/dev/null
docker image inspect forge-local/postgres-slim-trixie:18 >/dev/null 2>&1 \
  || bash scripts/build-image.sh postgres-slim-trixie >/dev/null \
  || fail "could not build postgres-slim-trixie"
docker run -d --name "${PG}" --network "${NET}" \
  -e POSTGRES_USER=paperclip -e POSTGRES_PASSWORD=pw -e POSTGRES_DB=paperclip \
  forge-local/postgres-slim-trixie:18 >/dev/null || fail "postgres failed to start"
sleep 10
docker run -d --name "${PC}" --network "${NET}" -p 0:3100 \
  -e "DATABASE_URL=postgres://paperclip:pw@${PG}:5432/paperclip" \
  -e BETTER_AUTH_SECRET=smokesmokesmokesmokesmokesmokesmoke \
  -e PAPERCLIP_AGENT_JWT_SECRET=smokesmokesmokesmokesmokesmoke \
  -e PAPERCLIP_PUBLIC_URL=http://localhost:3100 \
  forge-local/paperclip-slim-trixie:latest >/dev/null || fail "paperclip failed to start"
HP=$(docker port "${PC}" 3100/tcp | head -1 | awk -F: '{print $NF}')
ok=0
for _ in $(seq 1 90); do
  code=$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:${HP}/" 2>/dev/null || true)
  [[ "${code}" =~ ^(200|302|307|401)$ ]] && { ok=1; break; }
  sleep 1
done
[[ "${ok}" == 1 ]] || { docker logs "${PC}" 2>&1 | tail -30 >&2; fail "paperclip did not serve :3100"; }
pass "paperclip serves :3100 (HTTP ${code}) backed by forge postgres-slim-trixie:18"

echo
echo "FG-098b acceptance: all sections passed."
