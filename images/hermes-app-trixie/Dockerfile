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
# the v1.1.3 semver release at a tested point. Bumping = edit this one FROM
# line. Operators who run a different local ~/.hermes schema should build
# with the upstream tag matching their install before trusting it against
# the original data dir. The forge repo publishes `:1.1.3`;
# daily cron re-pulls the pinned upstream tag's digest.
#
# 2026-12-18 security bump v2026.8.13 (hermes-agent 0.20.1) → v1.0.7
# (hermes-agent 1.0.6): fixes GHSA-8hwc-9vw4-p6q9 (HIGH, gateway chat user
# runs host shell commands via /goal gate add), GHSA-jhq9-2fj9-wjvq (HIGH,
# dashboard git routes allow arbitrary file overwrite) and
# GHSA-rfch-f32v-386j (MEDIUM, plugin enable-gate bypass). Upstream
# migrates ~/.hermes state automatically on first start (v1.0 notes).
#
# 2026-12-21 routine bump v1.0.7 → v1.0.8 (weekly audit, no security
# reason; hermes-agent pip version stays 1.0.6). Upstream rolls up 416 PRs;
# full notes ship with v1.1.0.
#
# 2026-12-28 routine bump v1.0.8 → v1.1.2 (weekly audit, no security
# reason; pip hermes-agent stays 1.0.6, outside every published GHSA range).
# v1.1.0 notes: Hermes' own Docker sandbox no longer mounts the home folder
# as workspace; NeMo Relay plugins move to 1.x (`hermes doctor` flags them);
# retired xAI models need `hermes migrate xai --apply`.
#
# 2027-01-02 routine bump v1.1.2 → v1.1.3 (weekly audit, no security
# reason; pip hermes-agent stays 1.0.6). Speech-to-text runs locally by
# default; upstream adds poppler, a CJK font and the local speech engine.
#
# Upstream's ENTRYPOINT (docker/entrypoint-dispatch.sh → s6 /init) + CMD
# are inherited verbatim. The operator sets `command: gateway run` +
# API_SERVER_* env in compose (handoff §5.1); this image does not override.

FROM nousresearch/hermes-agent:v1.1.3

ARG GIT_SHA=unknown
ARG BUILD_TIMESTAMP=unknown

LABEL org.opencontainers.image.source="https://github.com/bboortz/forge"
LABEL org.opencontainers.image.licenses="Apache-2.0"
LABEL org.opencontainers.image.description="Nous Research Hermes agent engine (Debian trixie) with forge daily apt-upgrade overlay. Direct-FROM-upstream nousresearch/hermes-agent:v1.1.3 (v1.1.3 semver release); forge-signed. Inherits upstream s6-overlay entrypoint + gateway CMD verbatim."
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
