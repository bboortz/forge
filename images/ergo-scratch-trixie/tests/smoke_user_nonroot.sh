#!/usr/bin/env bash
# Smoke: runs as uid 65532 by default.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-ergo-scratch-trixie}"
IMAGE_TAG="${IMAGE_TAG:-2.19}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

user="$(docker inspect --format '{{.Config.User}}' "${IMAGE}")"
[[ "${user}" == "65532:65532" ]] || { echo "  ✗ USER = '${user}', expected 65532:65532" >&2; exit 1; }
echo "  ✓ USER = 65532:65532"
