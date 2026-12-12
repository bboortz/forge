#!/usr/bin/env bash
#
# Covers: FG-099
# CAPs:   image.paperclip-full
#
# The FULL Paperclip variant: same dual node+rust builder as the core, but
# keeps the bundled agent-CLI extras. Heavy cold build → 30-min matrix cell.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-099c]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

D=images/paperclip-full-trixie

# --- (1) dir + dual-builder shape + no rustup ---
say "1. paperclip-full-trixie dual-builder Dockerfile shape"
for f in Dockerfile image.yaml PROMISES.yaml scan-baseline.json sid-pins tests; do
  test -e "${D}/${f}" || fail "${D}/${f} missing"
done
grep -qE '^FROM \$\{BUILDER_RUST_REF\} AS rust-toolchain' "${D}/Dockerfile" \
  || fail "paperclip-full must FROM \${BUILDER_RUST_REF} AS rust-toolchain (FG-099)"
grep -qE '^FROM \$\{BUILDER_NODE_REF\} AS builder' "${D}/Dockerfile" \
  || fail "paperclip-full must FROM \${BUILDER_NODE_REF} AS builder"
if grep -qiE 'sh\.rustup\.rs|rustup-init' "${D}/Dockerfile"; then
  fail "paperclip-full must NOT install rustup (toolchain from builder/rust-trixie)"
fi
if grep -qE 'CORE PRUNE' "${D}/Dockerfile"; then
  fail "paperclip-full must NOT prune the agent-CLI extras (that's the slim variant)"
fi
pass "dual-builder shape correct; no rustup; no core-prune (keeps extras)"

# --- (2) L0.1 source inventory ---
say "2. paperclipai/paperclip registered as an L0.1 source for paperclip-full-trixie"
grep -qE '"github.com/paperclipai/paperclip".*paperclip-full-trixie' scripts/_upstream_sources.py \
  || fail "_upstream_sources.py must list paperclip-full-trixie"
python3 scripts/verify-source-inventory.py >/dev/null || fail "verify-source-inventory failed"
pass "source inventory in sync"

# --- (3) CAPs + traceability ---
say "3. CAP documented + traceability"
grep -q "^### image.paperclip-full\$" docs/specs/CAPABILITIES.md || fail "CAPABILITIES missing ### image.paperclip-full"
bash scripts/verify-traceability.sh >/dev/null || fail "traceability check failed"
pass "CAP registered + traceability green"

# --- heavy: build + smokes + serve. Set FG099_SKIP_BUILD=1 to skip. ---
if [[ "${FG099_SKIP_BUILD:-0}" == "1" ]]; then
  echo; echo "FG-099c: structural sections passed (build/smoke/serve skipped)."; exit 0
fi

# --- (4) builds + smokes (incl. agent-cli-extras PRESENT) ---
say "4. paperclip-full-trixie builds + all smokes pass (incl. agent-CLI extras present)"
BUILD_LOG="$(mktemp)"
bash scripts/build-image.sh paperclip-full-trixie >"${BUILD_LOG}" 2>&1 \
  || { tail -n 40 "${BUILD_LOG}" >&2; fail "build paperclip-full-trixie failed"; }
rm -f "${BUILD_LOG}"
for s in "${D}"/tests/smoke_*.sh; do
  [[ -f "$s" ]] || continue
  bash "$s" >/dev/null || fail "smoke failed: ${s}"
done
pass "built + all smokes green (Runner present, agent-CLI extras present)"

# --- (5) serves :3100 against the reused forge Postgres ---
say "5. paperclip-full serves :3100 against postgres-slim-trixie:18"
NET="fg099c-net-$$"; PG="fg099c-pg-$$"; PC="fg099c-pc-$$"
cleanup5(){ docker rm -f "${PC}" "${PG}" >/dev/null 2>&1 || true; docker network rm "${NET}" >/dev/null 2>&1 || true; }
trap cleanup5 EXIT
docker network create "${NET}" >/dev/null
docker image inspect forge-local/postgres-slim-trixie:18 >/dev/null 2>&1 \
  || bash scripts/build-image.sh postgres-slim-trixie >/dev/null || fail "could not build postgres-slim-trixie"
docker run -d --name "${PG}" --network "${NET}" \
  -e POSTGRES_USER=paperclip -e POSTGRES_PASSWORD=pw -e POSTGRES_DB=paperclip \
  forge-local/postgres-slim-trixie:18 >/dev/null || fail "postgres failed to start"
sleep 10
docker run -d --name "${PC}" --network "${NET}" -p 0:3100 \
  -e "DATABASE_URL=postgres://paperclip:pw@${PG}:5432/paperclip" \
  -e BETTER_AUTH_SECRET=smokesmokesmokesmokesmokesmokesmoke \
  -e PAPERCLIP_AGENT_JWT_SECRET=smokesmokesmokesmokesmokesmoke \
  -e PAPERCLIP_PUBLIC_URL=http://localhost:3100 \
  forge-local/paperclip-full-trixie:latest >/dev/null || fail "paperclip failed to start"
HP=$(docker port "${PC}" 3100/tcp | head -1 | awk -F: '{print $NF}')
ok=0
for _ in $(seq 1 90); do
  code=$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:${HP}/" 2>/dev/null || true)
  [[ "${code}" =~ ^(200|302|307|401)$ ]] && { ok=1; break; }
  sleep 1
done
[[ "${ok}" == 1 ]] || { docker logs "${PC}" 2>&1 | tail -30 >&2; fail "paperclip-full did not serve :3100"; }
pass "paperclip-full serves :3100 (HTTP ${code})"

echo
echo "FG-099c acceptance: all sections passed."
