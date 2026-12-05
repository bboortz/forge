# syntax=docker/dockerfile:1.7
#
# FG-099: forge-rooted Rust runtime slim base. Rust is the fleet's 5th
# language family (after Python/Go/Node/Zig — see memory/design-decisions.md
# § "Language family image pairs"). Published pre-builder; the companion
# `builder/rust-trixie` FROMs this (never `rust:1-slim-trixie` directly), so
# apt-upgrade state is uniform + version bumps happen in one place.
#
# Current consumers (post-FG-099):
#   - builder/rust-trixie (dogfood — the shared Rust from-source builder)
#
# Rust ships an official Debian-trixie Docker Hub image, so this pre-builder
# FROMs it literally (the Node/Go pattern, NOT the Zig tarball-install route).
# `verify-no-upstream-drift.sh` counts this literal FROM — `_EXPECTED` 9 → 10.
#
# Daily cron rebuilds this first so a fresh apt-upgrade propagates atomically
# to every downstream Rust consumer within 24h.

FROM rust:1-slim-trixie

ARG GIT_SHA=unknown
ARG BUILD_TIMESTAMP=unknown

LABEL org.opencontainers.image.source="https://github.com/bboortz/forge"
LABEL org.opencontainers.image.licenses="Apache-2.0"
LABEL org.opencontainers.image.description="Forge-rooted Rust 1.x runtime slim base — apt-upgraded + CA certs + dumb-init + native-link toolchain (gcc/pkg-config), for every Forge Rust consumer to FROM instead of rust:1-slim-trixie directly"
LABEL org.opencontainers.image.revision="${GIT_SHA}"
LABEL org.opencontainers.image.created="${BUILD_TIMESTAMP}"

COPY sid-pins/ /etc/apt/preferences.d/

# ca-certificates for outbound HTTPS (crates.io / git deps), dumb-init for PID 1
# signal forwarding, and the native-link toolchain (gcc + pkg-config + libssl-dev)
# so cargo can link crates with C deps (ring/openssl-sys/etc.) — rust:slim ships
# rustc+cargo but not a linker.
# hadolint ignore=DL3005,DL3008
RUN set -eux; \
    apt-get update; \
    apt-get -y --no-install-recommends upgrade; \
    apt-get -y --no-install-recommends install ca-certificates dumb-init gcc pkg-config libssl-dev; \
    rm -rf /var/lib/apt/lists/*

WORKDIR /
