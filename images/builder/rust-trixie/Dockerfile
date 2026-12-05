# syntax=docker/dockerfile:1.7
#
# FG-099: shared builder-base image for every Forge from-Rust-source image.
# Sibling to forge-builder-{go,node,python,zig}-trixie. Rust is the fleet's
# 5th language family (memory/design-decisions.md § "Language family image
# pairs").
#
# Pre-bakes:
#   - apt-get upgrade applied (trixie-security included)
#   - ca-certificates (TLS verify for cargo / curl / git)
#   - git + curl + jq (upstream release resolution + source clone; FG-013)
#   - make (crate build scripts); gcc + pkg-config + libssl-dev inherited
#     from the rust-slim-trixie pre-builder (native-link toolchain)
#   - syft (dpkg + cargo cataloger) via the forge mirror
#   - rustc + cargo inherited from the pre-builder
#
# First consumer: paperclip-{slim,full}-trixie compile the native Paperclip
# Runner on this builder (dropping FG-098's in-image rustup install).
#
# FG-065 invariant: FROMs the rust-slim-trixie pre-builder (never
# `rust:1-slim-trixie` directly). Daily cron rebuilds the pre-builder first
# (publish-pre-builders tier) → this image (publish-builders tier) → every
# Rust-source derivative within 24h.

ARG RUST_SLIM_REF=ghcr.io/bboortz/pre-builder/rust-slim-trixie:latest
# FG-066: syft via forge-signed mirror.
ARG SYFT_REF=ghcr.io/bboortz/mirror/syft:latest

# --- Stage 0: syft source (forge mirror) -------------------------------------
FROM ${SYFT_REF} AS syft-src

# --- Stage 1: builder base (Rust + Debian) -----------------------------------
FROM ${RUST_SLIM_REF}

ARG GIT_SHA=unknown
ARG BUILD_TIMESTAMP=unknown

LABEL org.opencontainers.image.source="https://github.com/bboortz/forge"
LABEL org.opencontainers.image.licenses="Apache-2.0"
LABEL org.opencontainers.image.description="Shared builder for Forge from-Rust-source images — Rust 1.x (rustc+cargo) + apt-upgraded + CA certs + syft + git/curl/jq/make + gcc/pkg-config native-link toolchain"
LABEL org.opencontainers.image.revision="${GIT_SHA}"
LABEL org.opencontainers.image.created="${BUILD_TIMESTAMP}"

# apt-upgrade + source-resolution tools. gcc/pkg-config/libssl-dev already
# come from the pre-builder.
# hadolint ignore=DL3008
RUN set -eux; \
    apt-get update; \
    apt-get -y --no-install-recommends upgrade; \
    apt-get -y --no-install-recommends install ca-certificates git curl jq make; \
    rm -rf /var/lib/apt/lists/*

# syft from the forge mirror.
COPY --from=syft-src /syft /usr/local/bin/syft

# Smoke the toolchain at build time so a broken image fails fast.
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
RUN set -eux; \
    rustc --version | head -1; \
    cargo --version | head -1; \
    syft version | head -1

WORKDIR /
