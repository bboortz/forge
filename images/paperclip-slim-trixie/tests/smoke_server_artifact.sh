#!/usr/bin/env bash
# Smoke — the server runtime bundle the CMD launches is present. Upstream's
# prod entry is @paperclipai/server's `build:runtime` output at
# /app/server/dist-runtime/index.mjs. Keep in sync with the Dockerfile
# WORKDIR /app + CMD node server/dist-runtime/index.mjs.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-paperclip-slim-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"
SERVER_ENTRY="${SERVER_ENTRY:-/app/server/dist-runtime/index.mjs}"

docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c "test -f '${SERVER_ENTRY}'" \
  || { echo "  ✗ server bundle missing at ${SERVER_ENTRY} (RK1: confirm CMD target)" >&2; exit 1; }
echo "  ✓ server bundle present at ${SERVER_ENTRY}"
