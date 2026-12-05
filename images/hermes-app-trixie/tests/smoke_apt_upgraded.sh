#!/usr/bin/env bash
# Smoke — the forge apt-upgrade overlay left a consistent dpkg state and the
# Hermes Python runtime is intact. `apt-get check` verifies no broken/half-
# configured packages after the upgrade; python3 presence confirms the upstream
# app runtime survived. (Actual "newer than base" CVE posture is tracked by
# scan-baseline.json, not asserted here — scan.nonzero-accepted.)
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-hermes-app-trixie}"
IMAGE_TAG="${IMAGE_TAG:-2026.8.13}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c 'apt-get check' >/dev/null 2>&1 \
  || { echo "  ✗ apt-get check failed — inconsistent dpkg state after upgrade" >&2; exit 1; }
docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c 'command -v python3 >/dev/null' \
  || { echo "  ✗ python3 missing — Hermes runtime broken" >&2; exit 1; }
echo "  ✓ apt-upgrade overlay consistent (apt-get check clean); python3 intact"
