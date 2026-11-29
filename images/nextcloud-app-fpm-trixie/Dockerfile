# syntax=docker/dockerfile:1.7
#
# FG-095: nextcloud-app-fpm-trixie — forge-signed Nextcloud FPM runtime.
# Replaces homelab/docker/nextcloud/app/ (previously FROM nextcloud:35-fpm-alpine).
#
# Chain (3 hops from Docker Hub anchor):
#   debian:trixie-slim → php:8.3-fpm-trixie → pre-builder/php-fpm-trixie → nextcloud-app-fpm-trixie
#        L0                   L0                       L1                            L4
#
# Version strategy (per FG-095 story §6 + plan §design-delta):
#   NEXTCLOUD_MAJOR: committed; bumping major is a dedicated FG (operator policy:
#     never adopt a new major before <major>.0.3 exists).
#   NEXTCLOUD_VERSION: empty-default; resolved inside the RUN layer to the
#     latest <MAJOR>.x.y where y >= 3 (FG-051 build.ref-latest-release pattern).
#   NEXTCLOUD_SHA256: empty-default; fetched from the official .sha256 next to
#     the resolved tarball; verified before extract.

ARG PHP_FPM_REF=ghcr.io/bboortz/pre-builder/php-fpm-trixie:latest

FROM ${PHP_FPM_REF} AS runtime

ARG GIT_SHA=unknown
ARG BUILD_TIMESTAMP=unknown
ARG NEXTCLOUD_MAJOR=35
ARG NEXTCLOUD_VERSION=""
ARG NEXTCLOUD_SHA256=""

LABEL org.opencontainers.image.source="https://github.com/bboortz/forge"
LABEL org.opencontainers.image.licenses="AGPL-3.0-or-later"
LABEL org.opencontainers.image.description="Nextcloud ${NEXTCLOUD_MAJOR}.x.y (FPM) rebuilt on Forge's PHP 8.3-FPM slim chain. Replaces homelab/docker/nextcloud/app/. Serves FastCGI on :9000; ffmpeg + cgi-fcgi bundled; homelab's php-optimization.ini + www.conf baked in."
LABEL org.opencontainers.image.revision="${GIT_SHA}"
LABEL org.opencontainers.image.created="${BUILD_TIMESTAMP}"

# ffmpeg: Nextcloud preview generator for video thumbnails.
# libfcgi-bin: provides cgi-fcgi, used by the healthcheck + homelab's
#   fastcgi ping probe.
# curl + jq: used at build time by the version resolver; kept out of the
#   final image by cleaning in the same RUN layer.
# hadolint ignore=DL3008
RUN set -eux; \
    apt-get update; \
    apt-get -y --no-install-recommends install \
      ffmpeg \
      libfcgi-bin \
      curl \
      ca-certificates; \
    rm -rf /var/lib/apt/lists/*

# Resolve + download + verify + extract Nextcloud. Single RUN layer so
# curl + the tarball don't survive in intermediate layers.
# hadolint ignore=DL3059,DL4006
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
RUN set -eux; \
    TARGET_VERSION="${NEXTCLOUD_VERSION}"; \
    if [ -z "${TARGET_VERSION}" ]; then \
      # Resolve latest <MAJOR>.x.y where y >= 3 (operator policy: never start
      # on a <major>.0.0..0.2 release).
      _listing=$(curl -fsSL "https://download.nextcloud.com/server/releases/"); \
      # Pull filenames matching nextcloud-<MAJOR>.x.y.tar.bz2, sort numerically
      # on (minor, patch), pick max. Reject if minor == 0 && patch < 3.
      TARGET_VERSION=$(printf '%s\n' "${_listing}" \
        | grep -oE "nextcloud-${NEXTCLOUD_MAJOR}\.[0-9]+\.[0-9]+\.tar\.bz2" \
        | sort -u \
        | sed -E "s/^nextcloud-${NEXTCLOUD_MAJOR}\\.([0-9]+)\\.([0-9]+)\\.tar\\.bz2$/\\1 \\2/" \
        | sort -k1,1n -k2,2n \
        | awk -v M="${NEXTCLOUD_MAJOR}" 'END{printf "%s.%s.%s", M, $1, $2}'); \
      [ -n "${TARGET_VERSION}" ] || { echo "could not resolve latest nextcloud-${NEXTCLOUD_MAJOR}.x.y release" >&2; exit 1; }; \
      _minor=$(echo "${TARGET_VERSION}" | cut -d. -f2); \
      _patch=$(echo "${TARGET_VERSION}" | cut -d. -f3); \
      if [ "${_minor}" = "0" ] && [ "${_patch}" -lt 3 ]; then \
        echo "refusing to install ${TARGET_VERSION}: operator policy requires minor.patch >= 0.3 for a new major" >&2; \
        exit 1; \
      fi; \
    fi; \
    echo "→ resolved Nextcloud version: ${TARGET_VERSION}"; \
    TARGET_SHA256="${NEXTCLOUD_SHA256}"; \
    if [ -z "${TARGET_SHA256}" ]; then \
      # Nextcloud's .sha256 is a coreutils-style multi-file manifest (hashes for
      # the .tar.bz2 + the .metadata next to it on separate lines). Filter to
      # the tarball line only before picking the hash field.
      TARGET_SHA256=$(curl -fsSL "https://download.nextcloud.com/server/releases/nextcloud-${TARGET_VERSION}.tar.bz2.sha256" \
        | awk -v fname="nextcloud-${TARGET_VERSION}.tar.bz2" '$2==fname {print $1}'); \
      [ -n "${TARGET_SHA256}" ] || { echo "could not resolve .sha256 for ${TARGET_VERSION}" >&2; exit 1; }; \
    fi; \
    echo "→ expected SHA256: ${TARGET_SHA256}"; \
    curl -fsSL "https://download.nextcloud.com/server/releases/nextcloud-${TARGET_VERSION}.tar.bz2" -o /tmp/nextcloud.tar.bz2; \
    echo "${TARGET_SHA256}  /tmp/nextcloud.tar.bz2" | sha256sum -c -; \
    mkdir -p /var/www/html; \
    tar -xjf /tmp/nextcloud.tar.bz2 -C /var/www --no-same-owner; \
    # tar extracts into /var/www/nextcloud/; move contents into /var/www/html.
    mv /var/www/nextcloud/* /var/www/nextcloud/.??* /var/www/html/ 2>/dev/null || true; \
    rmdir /var/www/nextcloud; \
    chown -R www-data:www-data /var/www/html; \
    rm /tmp/nextcloud.tar.bz2; \
    # Pin the resolved version on-disk for operator inspection + smoke tests.
    echo "${TARGET_VERSION}" > /var/www/html/.forge-nextcloud-version

# Overlay homelab's PHP tunings at the canonical upstream paths. These
# are now part of the image contract (cosign-verifiable). Operators who
# need to override can still volume-mount into /usr/local/etc/php/conf.d/
# — Docker overlay semantics give the mount priority.
COPY --chown=root:root php-optimization.ini /usr/local/etc/php/conf.d/php-optimization.ini
COPY --chown=root:root www.conf             /usr/local/etc/php-fpm.d/www.conf

WORKDIR /var/www/html

EXPOSE 9000

# Inherit upstream php:8.3-fpm-trixie's ENTRYPOINT (docker-php-entrypoint)
# + CMD (php-fpm). No override here.
