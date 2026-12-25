#!/usr/bin/env bash
# Smoke: the binary runs and reports the version pinned in the Dockerfile.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-ergo-scratch-trixie}"
IMAGE_TAG="${IMAGE_TAG:-2.19}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

dockerfile="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/Dockerfile"
pin="$(sed -n 's/^ARG ERGO_VERSION=//p' "${dockerfile}" | head -1)"
out="$(docker run --rm "${IMAGE}" --version 2>&1)" || { echo "  ✗ --version failed: ${out}" >&2; exit 1; }
[[ "${out}" == *"${pin#v}"* ]] || { echo "  ✗ expected ${pin}, got: ${out}" >&2; exit 1; }
echo "  ✓ ${out}"
