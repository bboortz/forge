#!/usr/bin/env bash
# Smoke — Nextcloud's application tree is populated at /var/www/html and
# owned by www-data.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-nextcloud-app-fpm-trixie}"
IMAGE_TAG="${IMAGE_TAG:-35}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

for f in version.php index.php occ config/config.sample.php; do
  docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c "test -e /var/www/html/${f}" \
    || { echo "  ✗ /var/www/html/${f} missing" >&2; exit 1; }
done
# Ownership: index.php must be www-data:www-data.
owner=$(docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c \
  'stat -c "%U:%G" /var/www/html/index.php')
if [[ "${owner}" != "www-data:www-data" ]]; then
  echo "  ✗ /var/www/html/index.php owned by ${owner}, expected www-data:www-data" >&2
  exit 1
fi
echo "  ✓ Nextcloud tree populated at /var/www/html + owned by www-data"
