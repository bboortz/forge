#!/usr/bin/env bash
# Smoke — upstream's entrypoint is inherited verbatim (parasitic pattern). The
# configured ENTRYPOINT must be non-empty and its first element executable
# inside the image. Hermes dispatches through docker/entrypoint-dispatch.sh →
# s6-overlay /init; we don't exercise it here (that needs real config/state —
# the API smoke covers a disposable-state boot).
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-hermes-app-trixie}"
IMAGE_TAG="${IMAGE_TAG:-2026.8.13}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

ENTRY=$(docker image inspect --format '{{index .Config.Entrypoint 0}}' "${IMAGE}" 2>/dev/null || true)
if [[ -z "${ENTRY}" ]]; then
  echo "  ✗ image has no ENTRYPOINT (upstream contract broken)" >&2
  exit 1
fi
docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c "test -x '${ENTRY}' || command -v '${ENTRY}' >/dev/null" \
  || { echo "  ✗ entrypoint '${ENTRY}' not executable in image" >&2; exit 1; }
echo "  ✓ upstream entrypoint '${ENTRY}' present + executable"
