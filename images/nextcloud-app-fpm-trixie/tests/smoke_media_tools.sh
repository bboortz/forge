#!/usr/bin/env bash
# Smoke — ffmpeg + cgi-fcgi are present (Debian replacements for alpine
# ffmpeg + fcgi that homelab previously installed via apk).
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-nextcloud-app-fpm-trixie}"
IMAGE_TAG="${IMAGE_TAG:-35}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

docker run --rm --entrypoint=/usr/bin/ffmpeg "${IMAGE}" -version >/dev/null 2>&1 \
  || { echo "  ✗ /usr/bin/ffmpeg missing or non-functional" >&2; exit 1; }
# cgi-fcgi has no --version / -V flag (usage help goes to stdout with rc=1).
# Presence check via test -x is the reliable shape.
docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c 'test -x /usr/bin/cgi-fcgi' \
  || { echo "  ✗ /usr/bin/cgi-fcgi missing or not executable" >&2; exit 1; }
echo "  ✓ ffmpeg + cgi-fcgi present"
