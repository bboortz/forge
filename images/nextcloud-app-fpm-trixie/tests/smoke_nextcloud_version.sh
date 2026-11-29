#!/usr/bin/env bash
# Smoke — Nextcloud application is present at the pinned major with patch >= 3.
#
# Parses version.php's $OC_VersionString line via awk (robust against the
# shell-$ escaping that bit the earlier grep-based form). The alternative is
# to read /var/www/html/.forge-nextcloud-version written by the Dockerfile
# RUN step; we prefer version.php because operators + grype also look there.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-nextcloud-app-fpm-trixie}"
IMAGE_TAG="${IMAGE_TAG:-35}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"
EXPECTED_MAJOR="${EXPECTED_MAJOR:-35}"

# Read the file inside the container, parse out X.Y.Z.
# Expected line: $OC_VersionString = '35.0.3';
# Use grep -oE (mawk + gawk + busybox-compatible) + head -1.
NC_VER=$(docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c \
  "grep -oE \"OC_VersionString[[:space:]]*=[[:space:]]*'[0-9]+\\.[0-9]+\\.[0-9]+'\" /var/www/html/version.php \
     | head -1 \
     | grep -oE \"[0-9]+\\.[0-9]+\\.[0-9]+\"")

if [[ -z "${NC_VER}" ]]; then
  echo "  ✗ could not parse Nextcloud version from /var/www/html/version.php" >&2
  exit 1
fi

case "${NC_VER}" in
  "${EXPECTED_MAJOR}."*)
    _patch=$(echo "${NC_VER}" | cut -d. -f3)
    _minor=$(echo "${NC_VER}" | cut -d. -f2)
    if [[ "${_minor}" == "0" && "${_patch}" -lt 3 ]]; then
      echo "  ✗ Nextcloud ${NC_VER} violates operator policy (requires minor.patch >= 0.3)" >&2
      exit 1
    fi
    echo "  ✓ Nextcloud ${NC_VER} (major ${EXPECTED_MAJOR}, patch policy satisfied)"
    ;;
  *)
    echo "  ✗ expected Nextcloud ${EXPECTED_MAJOR}.x.y, got: ${NC_VER}" >&2
    exit 1
    ;;
esac
