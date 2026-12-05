#!/usr/bin/env bash
# Smoke — cargo + rustc present and report 1.x; gcc + pkg-config (native-link
# toolchain) present.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-pre-builder/rust-slim-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

set +e
out=$(docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c 'cargo --version 2>&1')
rc=$?
set -e
if [[ ${rc} -ne 0 ]]; then
  echo "  ✗ cargo --version exited ${rc}:" >&2; echo "${out}" >&2; exit 1
fi
case "${out}" in
  cargo\ 1.*) echo "  ✓ ${out}" ;;
  *) echo "  ✗ expected 'cargo 1.x', got: ${out}" >&2; exit 1 ;;
esac
docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c 'command -v gcc >/dev/null && command -v pkg-config >/dev/null' \
  || { echo "  ✗ gcc or pkg-config missing (native-link toolchain)" >&2; exit 1; }
echo "  ✓ gcc + pkg-config present"
