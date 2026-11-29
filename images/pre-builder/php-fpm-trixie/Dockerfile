# syntax=docker/dockerfile:1.7
#
# FG-095: forge-rooted PHP 8.3 FPM runtime slim base. Published
# pre-builder; every Forge PHP-FPM runtime image FROMs this instead of
# `php:8.3-fpm-trixie` directly, so apt-upgrade state is uniform across
# the fleet + version bumps happen in one place.
#
# Current consumers (post-FG-095):
#   - nextcloud-app-fpm-trixie (first PHP consumer)
#
# PHP joins Forge as a runtime-only ecosystem anchor (like Postgres),
# NOT a language family. No `builder/php-trixie` ships alongside this
# pre-builder because PHP applications distribute as source files — no
# compile step needed. If a future PHP consumer needs pecl-compiled
# extensions, a `builder/php-trixie` is added then. The arch.language-
# family-image-pair invariant (FG-065) deliberately does not fire here;
# see memory/design-decisions.md § "PHP as runtime-only ecosystem anchor".
#
# Daily cron rebuilds this first so a fresh apt-upgrade propagates
# atomically to every downstream PHP consumer within 24h.
#
# Literal FROM (not ARG-indirected) so FG-042's upstream-grep invariant
# in `scripts/verify-no-upstream-drift.sh` can catch future drift.
# Mirrors debian-slim-trixie / node-slim-trixie convention.

FROM php:8.3-fpm-trixie

ARG GIT_SHA=unknown
ARG BUILD_TIMESTAMP=unknown

LABEL org.opencontainers.image.source="https://github.com/bboortz/forge"
LABEL org.opencontainers.image.licenses="Apache-2.0"
LABEL org.opencontainers.image.description="Forge-rooted PHP 8.3 FPM slim base — apt-upgraded + CA certs + dumb-init, for every Forge PHP-FPM consumer to FROM instead of php:8.3-fpm-trixie directly"
LABEL org.opencontainers.image.revision="${GIT_SHA}"
LABEL org.opencontainers.image.created="${BUILD_TIMESTAMP}"

COPY sid-pins/ /etc/apt/preferences.d/

# ca-certificates for outbound HTTPS (composer / downloads), dumb-init
# for proper PID 1 signal forwarding (matches node-slim-trixie convention).
# hadolint ignore=DL3005,DL3008
RUN set -eux; \
    apt-get update; \
    apt-get -y --no-install-recommends upgrade; \
    apt-get -y --no-install-recommends install ca-certificates dumb-init; \
    rm -rf /var/lib/apt/lists/*

WORKDIR /
