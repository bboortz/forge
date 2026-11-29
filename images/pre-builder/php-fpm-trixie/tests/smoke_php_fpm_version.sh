#!/usr/bin/env bash
# Smoke — /usr/local/sbin/php-fpm exists + reports 8.3.x.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-pre-builder/php-fpm-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

set +e
out=$(docker run --rm --entrypoint=/usr/local/sbin/php-fpm "${IMAGE}" -v 2>&1)
rc=$?
set -e
if [[ ${rc} -ne 0 ]]; then
  echo "  ✗ php-fpm -v exited ${rc}:" >&2
  echo "${out}" >&2
  exit 1
fi
case "${out}" in
  "PHP 8.3."*) echo "  ✓ php-fpm $(printf '%s' "${out}" | head -n1)" ;;
  *) echo "  ✗ expected PHP-FPM 8.3.x, got: ${out}" >&2; exit 1 ;;
esac
