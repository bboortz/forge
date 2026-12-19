#!/usr/bin/env bash
# Smoke — /bin/sh present (Alpine ships busybox ash as /bin/sh).
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-nextcloud-app-fpm-alpine}"
IMAGE_TAG="${IMAGE_TAG:-35}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c 'echo ok' | grep -x ok >/dev/null \
  || { echo "  ✗ /bin/sh missing" >&2; exit 1; }
echo "  ✓ /bin/sh present (Alpine busybox ash)"
