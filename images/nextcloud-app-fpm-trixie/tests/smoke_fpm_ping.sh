#!/usr/bin/env bash
# Smoke — php-fpm serves FastCGI on :9000; /ping responds pong.
# Uses the homelab-authored www.conf which declares ping.path = /ping.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-nextcloud-app-fpm-trixie}"
IMAGE_TAG="${IMAGE_TAG:-35}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

CID=$(docker run --rm -d -p 0:9000 "${IMAGE}")
trap 'docker rm -f "${CID}" >/dev/null 2>&1 || true' EXIT

# Resolve the host-side port docker chose.
PORT=$(docker port "${CID}" 9000/tcp | head -1 | awk -F: '{print $NF}')
[[ -n "${PORT}" ]] || { echo "  ✗ could not resolve host port for :9000" >&2; exit 1; }

# Poll readiness — up to 30s. cgi-fcgi comes from libfcgi-bin on the HOST
# (or we exec it inside the running container).
_ready=0
for _i in $(seq 1 30); do
  if docker exec "${CID}" sh -c 'SCRIPT_FILENAME=/ping SCRIPT_NAME=/ping REQUEST_METHOD=GET cgi-fcgi -bind -connect 127.0.0.1:9000' 2>/dev/null | grep 'pong' >/dev/null; then
    _ready=1
    break
  fi
  sleep 1
done
if [[ "${_ready}" -ne 1 ]]; then
  echo "  ✗ /ping did not respond pong within 30s" >&2
  docker logs "${CID}" | tail -20 >&2
  exit 1
fi
echo "  ✓ FastCGI /ping → pong on :9000 (host-port ${PORT})"
