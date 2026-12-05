#!/usr/bin/env bash
# Smoke — Hermes boots its OpenAI-compatible API server against DISPOSABLE
# state and answers GET /v1/models with 200 (handoff T2/T3). Mirrors the
# compose wiring from HANDOFF-paperclip-hermes.md §5.1 but against a throwaway
# data dir so the operator's real ~/.hermes is never touched.
#
# This is the strongest oracle for the parasitic image (proves the inherited
# s6/entrypoint actually starts + the gateway serves), but also the most
# environment-sensitive: it needs the container to reach PID 1 for s6. Set
# HERMES_SMOKE_SKIP=1 to skip in constrained CI where that isn't possible.
set -euo pipefail

if [[ "${HERMES_SMOKE_SKIP:-0}" == "1" ]]; then
  echo "  ⊘ skipped (HERMES_SMOKE_SKIP=1)"
  exit 0
fi

IMAGE_NAME="${IMAGE_NAME:-hermes-app-trixie}"
IMAGE_TAG="${IMAGE_TAG:-2026.8.13}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"
TIMEOUT="${TIMEOUT:-60}"

API_KEY="smoke-$$-$(head -c8 /dev/urandom | od -An -tx1 | tr -d ' \n')"
# Disposable Docker volume (not a host bind mount) so cleanup works even though
# the container writes root-owned files into it (handoff RK2) — `docker volume
# rm` doesn't care about file ownership, unlike a host `rm -rf`.
DATA_VOL="smoke-hermes-data-$$"
NAME="smoke-hermes-$$"
docker volume create "${DATA_VOL}" >/dev/null

# shellcheck disable=SC2317,SC2329  # invoked via `trap cleanup EXIT` below
cleanup() {
  local rc=$?
  if [[ $rc -ne 0 ]] && docker container inspect "${NAME}" >/dev/null 2>&1; then
    echo "--- hermes logs on failure ---" >&2
    docker logs "${NAME}" 2>&1 | tail -40 >&2 || true
    echo "--- end logs ---" >&2
  fi
  docker rm -f "${NAME}" >/dev/null 2>&1 || true
  docker volume rm "${DATA_VOL}" >/dev/null 2>&1 || true
  exit "${rc}"
}
trap cleanup EXIT

docker run -d --name "${NAME}" -p 0:8642 \
  -v "${DATA_VOL}:/opt/data" \
  -e API_SERVER_ENABLED=true \
  -e API_SERVER_HOST=0.0.0.0 \
  -e API_SERVER_PORT=8642 \
  -e API_SERVER_KEY="${API_KEY}" \
  "${IMAGE}" gateway run >/dev/null

HOST_PORT=$(docker port "${NAME}" 8642/tcp | head -1 | awk -F: '{print $NF}')
[[ -n "${HOST_PORT}" ]] || { echo "  ✗ could not resolve host port for 8642/tcp" >&2; exit 1; }

deadline=$(( $(date +%s) + TIMEOUT ))
while (( $(date +%s) < deadline )); do
  code=$(curl -s -o /dev/null -w '%{http_code}' \
    -H "Authorization: Bearer ${API_KEY}" \
    "http://localhost:${HOST_PORT}/v1/models" 2>/dev/null || true)
  if [[ "${code}" == "200" ]]; then
    echo "  ✓ GET /v1/models returned 200 (gateway booted against disposable state)"
    exit 0
  fi
  sleep 1
done

echo "  ✗ /v1/models did not return 200 within ${TIMEOUT}s (last code: ${code:-none})" >&2
exit 1
