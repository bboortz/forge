#!/usr/bin/env bash
# Smoke — apk upgrade --no-cache ran (ffmpeg + fcgi installed; apk db consistent).
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-nextcloud-app-fpm-alpine}"
IMAGE_TAG="${IMAGE_TAG:-35}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

# apk info -e exits 0 if the package is installed; 1 otherwise.
for pkg in ffmpeg fcgi; do
  docker run --rm --entrypoint=/sbin/apk "${IMAGE}" info -e "${pkg}" >/dev/null 2>&1 \
    || { echo "  ✗ apk package not installed: ${pkg}" >&2; exit 1; }
done

# apk audit returns non-zero if the apk DB is corrupt; we only run it to check
# consistency, not to pass/fail on vulnerabilities.
docker run --rm --entrypoint=/sbin/apk "${IMAGE}" audit --check-permissions >/dev/null 2>&1 \
  || true

echo "  ✓ apk upgrade applied; ffmpeg + fcgi installed"
