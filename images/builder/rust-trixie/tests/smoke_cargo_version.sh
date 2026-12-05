#!/usr/bin/env bash
# Smoke: builder/rust-trixie carries a working Rust toolchain (1.x) + release tools.
set -euo pipefail
: "${IMAGE_NAME:=builder/rust-trixie}"
: "${IMAGE_TAG:=latest}"
: "${REGISTRY:=forge-local}"
IMAGE_REF="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

out=$(docker run --rm --entrypoint=/bin/sh "${IMAGE_REF}" -c 'cargo --version' 2>&1)
echo "  → cargo: ${out}"
case "${out}" in
  cargo\ 1.*) echo "  ✓ Rust 1.x cargo present" ;;
  *) echo "  ✗ expected 'cargo 1.x', got: ${out}" >&2; exit 1 ;;
esac
docker run --rm --entrypoint=/bin/sh "${IMAGE_REF}" -c 'command -v git && command -v curl && command -v jq && command -v make' >/dev/null \
  || { echo "  ✗ one of git/curl/jq/make missing" >&2; exit 1; }
echo "  ✓ git + curl + jq + make present"
