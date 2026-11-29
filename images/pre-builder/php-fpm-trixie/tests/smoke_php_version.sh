#!/usr/bin/env bash
# Smoke — /usr/local/bin/php exists + reports 8.3.x.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-pre-builder/php-fpm-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

set +e
out=$(docker run --rm --entrypoint=/usr/local/bin/php "${IMAGE}" -v 2>&1)
rc=$?
set -e
if [[ ${rc} -ne 0 ]]; then
  echo "  ✗ php -v exited ${rc}:" >&2
  echo "${out}" >&2
  exit 1
fi
case "${out}" in
  "PHP 8.3."*) echo "  ✓ ${out%% (*}" ;;
  *) echo "  ✗ expected PHP 8.3.x, got: ${out}" >&2; exit 1 ;;
esac
