# syntax=docker/dockerfile:1.7
#
# FG-096: nextcloud-app-fpm-alpine — forge-signed Nextcloud FPM Alpine.
#
# Direct-FROM-upstream pattern (parasitic-upstream-runtime, see FG-096
# + CAPABILITIES.md § arch.parasitic-upstream-runtime). Allowed via
# _UPSTREAM_FROM_RUNTIME_EXEMPTIONS in scripts/verify-dockerfile-
# conformance.py as the second case after postgres-slim-trixie →
# postgres:18 (FG-026). Rebuilding Nextcloud from source would
# reproduce upstream's own 100+-line entrypoint logic + track 34 PHP
# extensions — the FG-095 trixie attempt proved the maintenance cost
# isn't justified for a 0-48h CVE-response edge over upstream's own
# daily rebuilds.
#
# Overlay = homelab's current docker/nextcloud/app/Dockerfile exactly:
#   - apk update + apk upgrade --no-cache (forge daily cadence on top)
#   - ffmpeg: Nextcloud preview generator for video thumbnails
#   - fcgi:   homelab's FastCGI /ping healthcheck probe
#   - two homelab PHP configs baked at canonical upstream paths
#
# Upstream's /entrypoint.sh (staging + occ upgrade + maintenance:install
# + *_FILE secret expansion + NEXTCLOUD_UPDATE=1) is inherited verbatim.
# CMD=php-fpm inherited too.

FROM nextcloud:35-fpm-alpine

ARG GIT_SHA=unknown
ARG BUILD_TIMESTAMP=unknown

LABEL org.opencontainers.image.source="https://github.com/bboortz/forge"
LABEL org.opencontainers.image.licenses="AGPL-3.0-or-later"
LABEL org.opencontainers.image.description="Nextcloud 35 FPM (Alpine) with forge daily apk-upgrade overlay + ffmpeg + fcgi + homelab's php-optimization.ini + www.conf. Direct-FROM-upstream nextcloud:35-fpm-alpine; forge-signed."
LABEL org.opencontainers.image.revision="${GIT_SHA}"
LABEL org.opencontainers.image.created="${BUILD_TIMESTAMP}"

# apk upgrade + the two package additions homelab's local Dockerfile
# already carries. --no-cache on each step keeps the apk DB clean.
# hadolint ignore=DL3018
RUN apk update \
 && apk upgrade --no-cache \
 && apk add --no-cache ffmpeg fcgi

# Homelab's PHP tunings baked at the canonical upstream paths.
# Operators can still volume-mount overrides onto /usr/local/etc/php/conf.d/
# — Docker overlay semantics give the mount priority.
COPY --chown=root:root php-optimization.ini /usr/local/etc/php/conf.d/php-optimization.ini
COPY --chown=root:root www.conf             /usr/local/etc/php-fpm.d/www.conf

# ENTRYPOINT=/entrypoint.sh + CMD=php-fpm inherited from upstream.
