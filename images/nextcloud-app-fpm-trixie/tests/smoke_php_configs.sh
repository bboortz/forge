#!/usr/bin/env bash
# Smoke — homelab's php-optimization.ini + www.conf are overlaid at the
# canonical upstream paths with the expected content markers.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-nextcloud-app-fpm-trixie}"
IMAGE_TAG="${IMAGE_TAG:-35}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

# php-optimization.ini — APCu tuning marker
docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c \
  'grep -q "^apc.shm_size=1G" /usr/local/etc/php/conf.d/php-optimization.ini' \
  || { echo "  ✗ /usr/local/etc/php/conf.d/php-optimization.ini missing apc.shm_size=1G" >&2; exit 1; }

# www.conf — three markers (listen, ping.path, ping.response)
for marker in "listen = 9000" "ping.path = /ping" "ping.response = pong"; do
  docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c \
    "grep -qF \"${marker}\" /usr/local/etc/php-fpm.d/www.conf" \
    || { echo "  ✗ /usr/local/etc/php-fpm.d/www.conf missing '${marker}'" >&2; exit 1; }
done
echo "  ✓ homelab php-optimization.ini + www.conf overlaid correctly"
