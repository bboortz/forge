#!/usr/bin/env bash
# Smoke: builder/rust-trixie carries a working syft binary.
set -euo pipefail
: "${IMAGE_NAME:=builder/rust-trixie}"
: "${IMAGE_TAG:=latest}"
: "${REGISTRY:=forge-local}"
IMAGE_REF="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

out=$(docker run --rm --entrypoint=/usr/local/bin/syft "${IMAGE_REF}" version 2>&1)
echo "${out}" | head -1
echo "${out}" | grep "^Application:.*syft" >/dev/null || {
  echo "  ✗ syft version banner not found" >&2; echo "${out}" >&2; exit 1; }
echo "  ✓ syft present + runnable"
