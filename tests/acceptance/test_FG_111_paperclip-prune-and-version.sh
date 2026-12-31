#!/usr/bin/env bash
#
# Covers: FG-111
# CAPs:   image.paperclip-slim, image.paperclip-full
#
# Both paperclip images ship without build tools and name their real release.
# Section 1 always runs. FG111_SKIP_BUILD=1 skips the build and the server.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-111]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

VARIANTS=(paperclip-slim-trixie paperclip-full-trixie)

say "1. both Dockerfiles delete dev packages, check it, and write the release number"
for v in "${VARIANTS[@]}"; do
  f="images/${v}/Dockerfile"
  grep -q -- '--config.modules-cache-max-age=0' "${f}" \
    || fail "${f}: without modules-cache-max-age=0 pnpm keeps the files for 7 days"
  grep -q 'dev packages left' "${f}" || fail "${f}: no guard on the files after the prune"
  grep -q '> .paperclip-build-version' "${f}" || fail "${f}: release number not written"
  # Both steps must come before the SBOM scan, or the SBOM lists the old state.
  stamp=$(grep -n '> .paperclip-build-version' "${f}" | cut -d: -f1)
  sbom=$(grep -n 'syft scan dir:/app/' "${f}" | cut -d: -f1)
  [[ "${stamp}" -lt "${sbom}" ]] || fail "${f}: SBOM is made before the release number is set"
  pass "${v}"
done

if [[ "${FG111_SKIP_BUILD:-0}" == "1" ]]; then
  echo; echo "FG-111: structural section passed (build/server skipped)."; exit 0
fi

say "2. slim image: no dev packages, one release number"
# The full image gets the same smokes in FG-099c, FG-100, FG-101 and FG-102. A second
# cold build here would exceed the time limit of a CI cell.
v=paperclip-slim-trixie
log="$(mktemp)"
bash scripts/build-image.sh "${v}" >"${log}" 2>&1 \
  || { tail -n 40 "${log}" >&2; fail "build ${v} failed"; }
rm -f "${log}"
for s in no_dev_packages release_version; do
  bash "images/${v}/tests/smoke_${s}.sh" >/dev/null || fail "${v}: smoke_${s}"
done
pass "${v}"

say "3. the running server reports the release"
IMG=forge-local/paperclip-slim-trixie:latest
want="$(docker run --rm --entrypoint=cat "${IMG}" /app/.paperclip-build-version)"
NET="fg111-net-$$"; PG="fg111-pg-$$"; PC="fg111-pc-$$"
cleanup() {
  docker rm -f "${PC}" "${PG}" >/dev/null 2>&1 || true
  docker network rm "${NET}" >/dev/null 2>&1 || true
}
trap cleanup EXIT
docker image inspect forge-local/postgres-slim-trixie:18 >/dev/null 2>&1 \
  || bash scripts/build-image.sh postgres-slim-trixie >/dev/null \
  || fail "could not build postgres-slim-trixie"
docker network create "${NET}" >/dev/null
docker run -d --name "${PG}" --network "${NET}" \
  -e POSTGRES_USER=paperclip -e POSTGRES_PASSWORD=pw -e POSTGRES_DB=paperclip \
  forge-local/postgres-slim-trixie:18 >/dev/null
for _ in $(seq 1 30); do
  docker exec "${PG}" pg_isready -q -h 127.0.0.1 -U paperclip 2>/dev/null && break
  sleep 1
done
# A healthy server hides its version from callers without a login. Mode local_trusted shows it, but
# listens on loopback only, so the question comes from inside the container. Do not stop the
# database to get the version: while the server is still starting, that makes it exit.
docker run -d --name "${PC}" --network "${NET}" \
  -e PAPERCLIP_DEPLOYMENT_MODE=local_trusted -e HOST=127.0.0.1 \
  -e "DATABASE_URL=postgres://paperclip:pw@${PG}:5432/paperclip" \
  -e BETTER_AUTH_SECRET=smokesmokesmokesmokesmokesmokesmoke \
  -e PAPERCLIP_AGENT_JWT_SECRET=smokesmokesmokesmokesmokesmoke \
  -e PAPERCLIP_PUBLIC_URL=http://localhost:3100 "${IMG}" >/dev/null
ask='fetch("http://127.0.0.1:3100/api/health")
  .then(r => r.json()).then(j => console.log(j.version ?? ""))'
got=""
deadline=$((SECONDS + 180))
while (( SECONDS < deadline )); do
  got="$(timeout 30 docker exec "${PC}" node -e "${ask}" 2>/dev/null || true)"
  [[ -n "${got}" ]] && break
  [[ "$(docker inspect -f '{{.State.Running}}' "${PC}")" == true ]] || break
  sleep 1
done
[[ "${got}" == "${want}" ]] || {
  docker inspect -f 'container: {{.State.Status}}, exit code {{.State.ExitCode}}' "${PC}" >&2
  docker logs "${PC}" 2>&1 | tail -n 30 | cut -c1-400 >&2
  fail "server says '${got}', image was built from '${want}'"
}
pass "server reports ${got}"

echo
echo "FG-111 acceptance: all sections passed."
