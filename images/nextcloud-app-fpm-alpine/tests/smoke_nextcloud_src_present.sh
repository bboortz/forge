#!/usr/bin/env bash
# Smoke — /usr/src/nextcloud/version.php readable (inherited from
# upstream; the staging source for upstream's entrypoint rsync).
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-nextcloud-app-fpm-alpine}"
IMAGE_TAG="${IMAGE_TAG:-35}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c 'test -r /usr/src/nextcloud/version.php' \
  || { echo "  ✗ /usr/src/nextcloud/version.php missing or unreadable" >&2; exit 1; }
echo "  ✓ /usr/src/nextcloud/version.php readable (upstream inherited)"
