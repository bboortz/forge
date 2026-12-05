#!/usr/bin/env bash
# Smoke — the optional native Rust "Runner" was compiled into the image
# (FG-098 iteration-2 "include extras"). Best-effort presence check: at least
# one executable whose name contains "runner" exists under /app.
#
# CONFIRM (RK-RUST/RK1): once the first `make build` pins upstream's exact
# Runner crate output path, tighten this to that absolute path.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-paperclip-slim-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

set +e
hits=$(docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c \
  'find /app -type f -perm -u+x -iname "*runner*" 2>/dev/null | head -5')
rc=$?
set -e
if [[ $rc -ne 0 || -z "${hits}" ]]; then
  echo "  ✗ no executable *runner* artifact found under /app" >&2
  echo "    (RK-RUST: confirm the Runner crate build output path)" >&2
  exit 1
fi
echo "  ✓ native Runner artifact present:"
# shellcheck disable=SC2001
echo "${hits}" | sed 's/^/      /'
