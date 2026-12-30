# syntax=docker/dockerfile:1.7
#
# FG-045: Uptime Kuma 2.5.9 on debian:trixie-slim via node:22-trixie-slim.
# Built from source because uptime-kuma isn't in Debian trixie (upstream
# only ships `louislam/uptime-kuma:*`, 1.6 GB, Debian 12 bookworm base,
# includes Chromium for browser-based synthetic monitors).
#
# Forge variant deliberately drops Chromium (saves ~200 MB). HTTP/TCP/
# Push/DNS/Ping probes all still work. Browser-based monitors (Playwright)
# are out of scope — if an operator needs them, add a sibling
# `uptime-kuma-browser-slim-trixie` later.
#
# Shell + apt KEPT at runtime (slim contract — see image.has-shell CAP).
# Runs as nonroot uid 1000 (upstream's `node` user convention).

# FG-048: builder stage FROMs forge-builder-node-trixie (shared Node 24
# LTS + corepack + apt-upgraded + syft + git/curl/jq + native-dep toolchain).
# FG-061: runtime migrated from upstream node:24-trixie-slim to the new
# forge-rooted `node-slim-trixie` pre-builder, so apt-upgrade state is
# shared with every other Forge Node runtime (psitransfer, future).
ARG BUILDER_NODE_REF=ghcr.io/bboortz/builder/node-trixie:latest
ARG NODE_SLIM_REF=ghcr.io/bboortz/pre-builder/node-slim-trixie:latest
ARG BASE_NODE_SLIM_REF=ghcr.io/bboortz/base/node-slim-trixie:0.1
# FG-031: /hc for docker-native HEALTHCHECK.
ARG HC_REF=ghcr.io/bboortz/hc:0.1.0
# Track upstream's latest GitHub release. Empty default → build-time
# resolves via GitHub API (FG-013 pattern). Pin to an exact tag by passing
# --build-arg UPTIME_KUMA_VERSION=2.5.9 for reproducible local builds.
ARG UPTIME_KUMA_VERSION=
# Optional GitHub API token. CI passes secrets.GITHUB_TOKEN via
# --build-arg for the authenticated 5000/hr rate limit (vs 60/hr
# unauthenticated — hits HTTP 403 on shared GHA runner IPs during
# matrix publish). Fix for 2026-11-14 run 43613702946 flake. See
# cadvisor-slim-trixie's Dockerfile for the DL3064 suppression rationale.
# hadolint ignore=DL3064
ARG GITHUB_TOKEN=

# --- Stage 0: hc source ------------------------------------------------------
FROM ${HC_REF} AS hc

# --- Stage 1: Node builder (npm ci + emit SBOM) -----------------------------
# FG-048: shared forge-signed Node 24 builder base. git/curl/jq/make/g++/
# python3/dumb-init/syft all pre-baked, apt-upgraded. No per-image apt-install
# needed here — we only clone + npm ci + npm run build + syft emit.
FROM ${BUILDER_NODE_REF} AS builder

ARG UPTIME_KUMA_VERSION
# hadolint ignore=DL3064
ARG GITHUB_TOKEN

WORKDIR /src
# Resolve the target tag: use UPTIME_KUMA_VERSION if provided, else fetch
# upstream's latest GitHub release at build time. Shallow clone at that
# tag. Bake the resolved tag + sha into /tmp for the labels step.
# pipefail set via SHELL (DL4006); cd into /src for the clone is
# intentional (DL3003).
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
# hadolint ignore=DL3003
RUN set -eux; \
    TARGET_REF="${UPTIME_KUMA_VERSION}"; \
    if [ -z "${TARGET_REF}" ]; then \
      TARGET_REF="$(curl -fsSL \
        ${GITHUB_TOKEN:+-H "Authorization: Bearer ${GITHUB_TOKEN}"} \
        https://api.github.com/repos/louislam/uptime-kuma/releases/latest \
        | jq -r '.tag_name // empty')"; \
      [ -n "${TARGET_REF}" ] || { echo "could not resolve latest release" >&2; exit 1; }; \
    fi; \
    echo "${TARGET_REF}" > /tmp/target-ref; \
    git clone --depth 1 --branch "${TARGET_REF}" \
      https://github.com/louislam/uptime-kuma.git .; \
    GIT_REVISION="$(git rev-parse --short HEAD)"; \
    echo "${GIT_REVISION}" > /tmp/git-revision

# Install FULL deps (incl. devDependencies) so `vite build` can run.
# PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=1 is upstream's own escape hatch.
# PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1 handles the Playwright side.
ENV PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=1 \
    PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1 \
    NPM_CONFIG_AUDIT=false \
    NPM_CONFIG_FUND=false
RUN set -eux; \
    npm ci

# CVE-2026-126837 (GHSA-qmhq-mh7j-xr7c, CRITICAL): every upstream release and
# master pin mongodb ~4.17.2; the fix exists only in >= 7.8.0. Only the MongoDB
# monitor type uses the driver; smoke_mongodb_monitor.sh runs it against a real
# server. The step does nothing once upstream ships >= 7.8.0: remove it then.
ARG MONGODB_DRIVER_VERSION=7.10.1
RUN set -eux; \
    have="$(node -p 'require("mongodb/package.json").version')"; \
    if [ "$(printf '%s\n' 7.8.0 "${have}" | sort -V | head -1)" != "7.8.0" ]; then \
      npm install --save-exact "mongodb@${MONGODB_DRIVER_VERSION}"; \
    fi

# Build the Vue SPA into /src/dist/. The server serves dist/index.html at
# :3001/ once the compile is complete.
RUN set -eux; \
    npm run build

# Prune dev deps after the frontend has been built. Shrinks node_modules
# from ~450 MB to ~250 MB.
RUN set -eux; \
    npm prune --omit=dev

# Stage overlay: just /app (uptime-kuma's single app tree).
RUN set -eux; \
    mkdir -p /out/app /out/app/data; \
    cp -a /src/. /out/app/; \
    # Drop obvious build-time cruft that doesn't belong at runtime.
    rm -rf /out/app/.git /out/app/.github /out/app/docker /out/app/test \
           /out/app/node_modules/.cache

# SBOM — dpkg (base layer) + npm (node_modules graph).
RUN syft scan dir:/src/ -o cyclonedx-json > /sbom.json

# --- Stage 3: runtime (forge-rooted node-slim-trixie) ------------------------
# FG-061: runtime now FROMs node-slim-trixie (not node:24-trixie-slim
# upstream). ca-certificates + dumb-init are already baked by the pre-
# builder; we only apt-install iputils-ping here (FG-055 — Ping monitor
# type).
FROM ${BASE_NODE_SLIM_REF}

ARG GIT_SHA=unknown
ARG BUILD_TIMESTAMP=unknown


# FG-077: base/node-slim-trixie defaults USER 65532 (nonroot). Override to
# USER 0 for the apt-install block below; the Dockerfile sets USER node
# later (line ~148) so runtime stays nonroot.
USER 0
LABEL org.opencontainers.image.source="https://github.com/bboortz/forge"
LABEL org.opencontainers.image.licenses="MIT"
LABEL org.opencontainers.image.description="Minimal, continuously patched Uptime Kuma (slim-trixie runtime; shell + apt kept; Chromium / browser monitors deliberately excluded — use the louislam upstream image if you need those)"
LABEL org.opencontainers.image.revision="${GIT_SHA}"
LABEL org.opencontainers.image.created="${BUILD_TIMESTAMP}"
# Note: image.version here refers to Forge's variant tag ("latest").
# Upstream's resolved uptime-kuma version is baked in via the "about"
# page / server/version.json inside the shipped /app tree.

COPY sid-pins/ /etc/apt/preferences.d/

# FG-055 + FG-061: node-slim-trixie already ships ca-certificates +
# dumb-init. Only iputils-ping needs adding here (for the Ping monitor
# type in Uptime Kuma).
# hadolint ignore=DL3008
RUN set -eux; \
    apt-get update; \
    apt-get -y --no-install-recommends install iputils-ping; \
    rm -rf /var/lib/apt/lists/*

COPY --from=builder /out/app /app
COPY --from=builder /sbom.json /sbom.json

# FG-031: /hc from the pinned hc image.
COPY --from=hc /hc /hc

# The upstream `node` user already exists in node:22-trixie-slim (uid 1000).
# Transfer ownership of /app and /app/data.
RUN set -eux; \
    chown -R node:node /app

WORKDIR /app
# hadolint ignore=DL3002,DL3066
USER node

EXPOSE 3001

# Writable sqlite data dir (consumers typically mount a named volume here).
VOLUME ["/app/data"]

# FG-031: self-healthcheck via /hc → /api/entry-page (always 200 whether
# the setup wizard is active or the app is fully configured). GET / is
# a 302 redirect to /setup-database pre-config, so /hc default (200-only)
# would flap; /api/entry-page is an Express JSON handler that stays 200.
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=5 \
  CMD ["/hc", "-t", "3", "http://127.0.0.1:3001/api/entry-page"]

ENTRYPOINT ["/usr/bin/dumb-init", "--"]
CMD ["node", "server/server.js"]
