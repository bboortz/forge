#!/usr/bin/env bash
# Smoke — /entrypoint.sh (inherited from upstream nextcloud:fpm-alpine)
# is present + executable. We don't exercise the entrypoint here;
# homelab's `make deploy-nextcloud-upgrade` is the integration gate.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-nextcloud-app-fpm-alpine}"
IMAGE_TAG="${IMAGE_TAG:-35}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c 'test -x /entrypoint.sh' \
  || { echo "  ✗ /entrypoint.sh missing or not executable" >&2; exit 1; }
echo "  ✓ /entrypoint.sh executable (upstream inherited)"
