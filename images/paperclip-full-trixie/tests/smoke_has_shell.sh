#!/usr/bin/env bash
# Smoke — /bin/sh + coreutils KEPT in the runtime (slim contract; counterpart
# to image.no-shell). Operators get `docker exec -it <c> sh` ergonomics.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-paperclip-full-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c 'echo ok' | grep -x ok >/dev/null \
  || { echo "  ✗ /bin/sh missing or non-functional" >&2; exit 1; }
echo "  ✓ /bin/sh present (slim contract)"
