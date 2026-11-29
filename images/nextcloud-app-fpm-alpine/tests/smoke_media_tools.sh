#!/usr/bin/env bash
# Smoke — ffmpeg + cgi-fcgi executables present (homelab's overlay).
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-nextcloud-app-fpm-alpine}"
IMAGE_TAG="${IMAGE_TAG:-35}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

docker run --rm --entrypoint=/usr/bin/ffmpeg "${IMAGE}" -version >/dev/null 2>&1 \
  || { echo "  ✗ /usr/bin/ffmpeg missing or non-functional" >&2; exit 1; }
# cgi-fcgi has no --version flag; presence check via test -x.
docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c 'test -x /usr/bin/cgi-fcgi' \
  || { echo "  ✗ /usr/bin/cgi-fcgi missing or not executable" >&2; exit 1; }
echo "  ✓ ffmpeg + cgi-fcgi present"
