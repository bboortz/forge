#!/usr/bin/env bash
# Smoke — /bin/sh present (inherited from the Debian-trixie upstream). Hermes'
# own s6/entrypoint is a shell program; operators also get `docker exec` access.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-hermes-app-trixie}"
IMAGE_TAG="${IMAGE_TAG:-1.0.8}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c 'echo ok' | grep -x ok >/dev/null \
  || { echo "  ✗ /bin/sh missing or non-functional" >&2; exit 1; }
echo "  ✓ /bin/sh present"
