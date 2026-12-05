#!/usr/bin/env bash
# Smoke — /hc is present + executable (FG-031). The baked HEALTHCHECK polls
# http://127.0.0.1:3100/. We assert presence/executability here (not a live
# probe — the dashboard needs an external Postgres to serve, exercised in the
# FG-098 acceptance test's postgres-backed scenario).
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-paperclip-full-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c 'test -x /hc' \
  || { echo "  ✗ /hc missing or not executable" >&2; exit 1; }
echo "  ✓ /hc present + executable"
