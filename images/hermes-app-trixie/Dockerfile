# syntax=docker/dockerfile:1.7
#
# FG-098: hermes-app-trixie — forge-signed Nous Research Hermes agent engine.
#
# Direct-FROM-upstream pattern (parasitic-upstream-runtime, see FG-096 +
# CAPABILITIES.md § arch.parasitic-upstream-runtime). Allowed via
# _UPSTREAM_FROM_RUNTIME_EXEMPTIONS in scripts/verify-dockerfile-
# conformance.py as the THIRD case after:
#   - postgres-slim-trixie      → postgres:18            (FG-026)
#   - nextcloud-app-fpm-alpine  → nextcloud:35-fpm-alpine (FG-096)
#
# Why parasitic (not from-source): nousresearch/hermes-agent ships a
# Debian-13 (trixie) image whose install path is `uv sync` against a
# committed uv.lock + an s6-overlay supervision tree + a multi-stage
# entrypoint-dispatch.sh (UID/GID remap, volume-ownership fixes, per-
# profile gateway service slots, config migrations) + prebuilt TUI/
# dashboard assets. Rebuilding that from source reproduces upstream's own
# ~500-line entrypoint + s6-rc wiring for a 0-48h CVE-response edge over
# upstream's own daily rebuilds — the FG-095 liability we decline. Forge
# adds: the signed identity + a daily apt-upgrade overlay on top.
#
# Version pin (handoff RK3 — state-schema drift): the literal tag pins the
# the v2026.8.13 CalVer release at a tested point. Bumping = edit this one FROM
# line. Operators who run a different local ~/.hermes schema should build
# with the upstream tag matching their install before trusting it against
# the original data dir. The forge repo publishes `:2026.8.13`;
# daily cron re-pulls the pinned upstream tag's digest.
#
# Upstream's ENTRYPOINT (docker/entrypoint-dispatch.sh → s6 /init) + CMD
# are inherited verbatim. The operator sets `command: gateway run` +
# API_SERVER_* env in compose (handoff §5.1); this image does not override.

FROM nousresearch/hermes-agent:v2026.8.13

ARG GIT_SHA=unknown
ARG BUILD_TIMESTAMP=unknown

LABEL org.opencontainers.image.source="https://github.com/bboortz/forge"
LABEL org.opencontainers.image.licenses="Apache-2.0"
LABEL org.opencontainers.image.description="Nous Research Hermes agent engine (Debian trixie) with forge daily apt-upgrade overlay. Direct-FROM-upstream nousresearch/hermes-agent:v2026.8.13 (v2026.8.13 CalVer release); forge-signed. Inherits upstream s6-overlay entrypoint + gateway CMD verbatim."
LABEL org.opencontainers.image.revision="${GIT_SHA}"
LABEL org.opencontainers.image.created="${BUILD_TIMESTAMP}"

# Forge daily apt-upgrade cadence on top of upstream. --no-install-recommends
# keeps the overlay tight; we add no packages (handoff adds none). Run as the
# image's default user context (upstream owns UID handling in its entrypoint);
# apt needs root, and upstream's final USER is root at image build time.
# hadolint ignore=DL3008
RUN set -eux; \
    apt-get update; \
    apt-get -y --no-install-recommends upgrade; \
    rm -rf /var/lib/apt/lists/*

# ENTRYPOINT=docker/entrypoint-dispatch.sh + CMD inherited from upstream.
