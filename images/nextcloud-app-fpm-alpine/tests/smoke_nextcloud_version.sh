#!/usr/bin/env bash
# Smoke — /usr/src/nextcloud/version.php declares OC_VersionString starting
# with the major (default 35). No `.0.3` policy gate — upstream chose the pin
# for the `35-fpm-alpine` tag; forge inherits whatever they publish.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-nextcloud-app-fpm-alpine}"
IMAGE_TAG="${IMAGE_TAG:-35}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"
EXPECTED_MAJOR="${EXPECTED_MAJOR:-35}"

NC_VER=$(docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c \
  "grep -oE \"OC_VersionString[[:space:]]*=[[:space:]]*'[0-9]+\\.[0-9]+\\.[0-9]+'\" /usr/src/nextcloud/version.php \
     | head -1 \
     | grep -oE \"[0-9]+\\.[0-9]+\\.[0-9]+\"")

if [[ -z "${NC_VER}" ]]; then
  echo "  ✗ could not parse Nextcloud version from /usr/src/nextcloud/version.php" >&2
  exit 1
fi

case "${NC_VER}" in
  "${EXPECTED_MAJOR}."*)
    echo "  ✓ Nextcloud ${NC_VER} (major ${EXPECTED_MAJOR})"
    ;;
  *)
    echo "  ✗ expected Nextcloud ${EXPECTED_MAJOR}.x.y, got: ${NC_VER}" >&2
    exit 1
    ;;
esac
