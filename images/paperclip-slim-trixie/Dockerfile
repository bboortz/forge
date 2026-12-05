# syntax=docker/dockerfile:1.7
#
# FG-098: paperclip-slim-trixie — the Paperclip agent control plane + PWA
# dashboard, built FROM SOURCE (build.from-node-source, FG-050 pattern).
#
# Upstream (paperclipai/paperclip) is a pnpm 9.15+ / Turbo monorepo
# (packages/{cli,server,ui,skills,tools,integrations}); the server + PWA
# listen on :3100. Built from source rather than mirrored because the only
# prebuilt image is a community nightly (ghcr.io/ben-ranford/paperclip);
# Forge wants the signed identity + daily patch cadence on a trixie base.
#
# Optional extras INCLUDED (operator choice, FG-098 iteration-2): the
# native Rust "Runner" + the Python-CLI integration surface. The Runner is
# compiled in-stage from a pinned rustup toolchain because Forge has no
# builder/rust-trixie yet (RK-RUST; backlogged in docs/plan/IDEAS.md — when
# that language-family pair lands, drop the rustup block and add a
# `FROM ${BUILDER_RUST_REF} AS runner-builder` stage instead).
#
# Shell + apt KEPT at runtime (slim contract — image.has-shell). Runs
# nonroot (base/node-slim-trixie default uid 65532).
#
# FG-098 FIRST-BUILD CONFIRM POINTS (RK1/RK-RUST) — all three resolved against
# the cloned repo on the first `make build`:
#   (a) `pnpm build` = `pnpm -r build` (root script) emits each package's dist/.
#   (b) the Rust Runner builds transitively during `pnpm build` (cargo on PATH)
#       and is vendored into server/dist/vendor/paperclip-runner/bin/.
#   (c) upstream's prod entry is the server runtime bundle
#       server/dist-runtime/index.mjs (built via `build:runtime`) — WORKDIR
#       /app + CMD node server/dist-runtime/index.mjs. The full app tree +
#       prod node_modules are copied (UI served from ui/dist with SERVE_UI).
# Note: with the agent-CLI extras opted in (FG-098 iteration-2), the bundled
# prod binaries (codex/claude-sdk/copilot/googleapis/...) make this inherently
# a multi-GB image; a future `paperclip-core-slim-trixie` sibling could drop
# them for a small variant (see plan doc).

ARG BUILDER_NODE_REF=ghcr.io/bboortz/builder/node-trixie:latest
ARG BASE_NODE_SLIM_REF=ghcr.io/bboortz/base/node-slim-trixie:0.1
# FG-031: /hc for docker-native HEALTHCHECK.
ARG HC_REF=ghcr.io/bboortz/hc:0.1.0
# Track upstream's latest GitHub release (CalVer, e.g. v2026.1202.0). Empty
# default → build-time resolves via GitHub API (FG-050 pattern). Pin exactly
# with --build-arg PAPERCLIP_VERSION=v2026.1202.0 for a reproducible build.
ARG PAPERCLIP_VERSION=
# Authenticated GitHub API token for the 5000/hr limit on shared CI IPs.
# hadolint ignore=DL3064
ARG GITHUB_TOKEN=
# Pinned Rust toolchain for the native Runner (RK-RUST). Bump deliberately.
ARG RUST_VERSION=1.84.0

# --- Stage 0: hc source ------------------------------------------------------
FROM ${HC_REF} AS hc

# --- Stage 1: Node + Rust builder (pnpm install + build + emit SBOM) --------
# FG-048 builder base: Node 24 LTS + corepack (npm/pnpm/yarn) + git/curl/jq +
# make/g++/python3 + syft, apt-upgraded. We add only a pinned Rust toolchain
# for the native Runner (RK-RUST) on top.
FROM ${BUILDER_NODE_REF} AS builder

ARG PAPERCLIP_VERSION
# hadolint ignore=DL3064
ARG GITHUB_TOKEN
ARG RUST_VERSION

# Build at /app (NOT /src): the server runtime bundle bakes ABSOLUTE paths to
# externalized native deps (e.g. /app/node_modules/.pnpm/postgres@.../...), so
# the build dir must equal the runtime dir or prod `node` can't resolve them.
WORKDIR /app
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Resolve the target release tag (CalVer) + shallow-clone it. Mirrors
# uptime-kuma-slim-trixie's resolver exactly.
# hadolint ignore=DL3003
RUN set -eux; \
    TARGET_REF="${PAPERCLIP_VERSION}"; \
    if [ -z "${TARGET_REF}" ]; then \
      TARGET_REF="$(curl -fsSL \
        ${GITHUB_TOKEN:+-H "Authorization: Bearer ${GITHUB_TOKEN}"} \
        https://api.github.com/repos/paperclipai/paperclip/releases/latest \
        | jq -r '.tag_name // empty')"; \
      [ -n "${TARGET_REF}" ] || { echo "could not resolve latest release" >&2; exit 1; }; \
    fi; \
    echo "${TARGET_REF}" > /tmp/target-ref; \
    git clone --depth 1 --branch "${TARGET_REF}" \
      https://github.com/paperclipai/paperclip.git .; \
    GIT_REVISION="$(git rev-parse --short HEAD)"; \
    echo "${GIT_REVISION}" > /tmp/git-revision

# RK-RUST: install the pinned Rust toolchain so the native Runner compiles
# during the Paperclip build (upstream builds it when cargo is on PATH).
ENV RUSTUP_HOME=/usr/local/rustup \
    CARGO_HOME=/usr/local/cargo \
    PATH=/usr/local/cargo/bin:$PATH
RUN set -eux; \
    curl -fsSL https://sh.rustup.rs | sh -s -- \
      -y --no-modify-path --profile minimal --default-toolchain "${RUST_VERSION}"; \
    rustc --version; cargo --version

# Install workspace deps. corepack resolves pnpm from the repo's
# packageManager field (FG-048 builder has corepack enabled).
ENV NPM_CONFIG_AUDIT=false \
    NPM_CONFIG_FUND=false \
    PAPERCLIP_BUILD_RUNNER=1
RUN set -eux; \
    corepack enable; \
    pnpm install --frozen-lockfile

# Build all workspace packages (UI, plugin SDK, server, native Runner).
RUN set -eux; \
    pnpm build

# Build the server's self-contained runtime bundle (server/dist-runtime/
# index.mjs) — upstream paperclipai/paperclip's own Dockerfile ships THIS as
# the production entry (CMD node server/dist-runtime/index.mjs). The bundle
# inlines the workspace packages, so prod `node` never resolves the internal
# dev exports (./src/*.ts) that break a server-only deploy.
RUN set -eux; \
    pnpm --filter @paperclipai/server build:runtime

# Prune to production dependencies (drops storybook/turbo/vitest/the native TS
# compiler + other devDeps) so the copied node_modules matches upstream's prod
# deps stage rather than the full dev closure.
RUN set -eux; \
    pnpm install --prod --frozen-lockfile --ignore-scripts

# Trim the /app tree in place before it's copied to the runtime (upstream
# copies the full app + node_modules; the PWA UI is served from ui/dist with
# SERVE_UI=true). Drop cruft: the ~1 GB Rust target/ (runner binary already
# vendored into server/dist), wrong-platform optional binaries (musl/baseline/
# other-arch — never loaded on linux/amd64 glibc), source maps, test trees, and
# source-only top-level dirs.
RUN set -eux; \
    find /app -type d \( -name target -o -name .turbo -o -name .cache -o -name __tests__ \) \
      -prune -exec rm -rf {} + 2>/dev/null || true; \
    find /app -type f \( -name '*.map' -o -name '*.test.js' -o -name '*.spec.js' \) -delete 2>/dev/null || true; \
    find /app -type d \
      \( -name '*-musl' -o -name '*baseline*' -o -name '*darwin*' -o -name '*win32*' \
         -o -name '*-arm64' -o -name '*aarch64*' \) \
      -prune -exec rm -rf {} + 2>/dev/null || true; \
    rm -rf /app/.git /app/.github \
      /app/evals /app/tests /app/docs /app/doc \
      /app/screenshots /app/announcements /app/maps /app/report

# SBOM — dpkg (base) + npm (node_modules graph) + cargo (Runner crate).
RUN syft scan dir:/app/ -o cyclonedx-json > /sbom.json

# --- Stage 2: runtime (forge-rooted base/node-slim-trixie) -------------------
FROM ${BASE_NODE_SLIM_REF}

ARG GIT_SHA=unknown
ARG BUILD_TIMESTAMP=unknown

# base/node-slim-trixie defaults USER 65532. Override to root for the apt
# block; USER 65532 is restored before ENTRYPOINT.
USER 0
LABEL org.opencontainers.image.source="https://github.com/bboortz/forge"
LABEL org.opencontainers.image.licenses="MIT"
LABEL org.opencontainers.image.description="Minimal, continuously patched Paperclip control plane + PWA dashboard (slim-trixie; shell + apt kept). Built from paperclipai/paperclip source on base/node-slim-trixie; includes the native Rust Runner + Python-CLI integration surface."
LABEL org.opencontainers.image.revision="${GIT_SHA}"
LABEL org.opencontainers.image.created="${BUILD_TIMESTAMP}"

COPY sid-pins/ /etc/apt/preferences.d/

# RK-PYRUNTIME: Python-CLI integrations need python3 at runtime;
# base/node-slim-trixie is Node-only. Add the minimal interpreter.
# hadolint ignore=DL3008
RUN set -eux; \
    apt-get update; \
    apt-get -y --no-install-recommends install python3; \
    rm -rf /var/lib/apt/lists/*

COPY --from=builder /app /app
COPY --from=builder /sbom.json /sbom.json
# FG-031: /hc from the pinned hc image.
COPY --from=hc /hc /hc

# base/node-slim-trixie ships uid 65532 (nonroot); own the app tree + the
# Paperclip data/state dir operators mount a volume onto.
RUN set -eux; \
    mkdir -p /paperclip; \
    chown -R 65532:65532 /app /paperclip

WORKDIR /app
USER 65532

# Runtime env mirrors upstream paperclipai/paperclip's own Dockerfile defaults
# (and the homelab reference deployment, docker/paperclip-hermes). The
# deployment-mode pair is REQUIRED: the default auth mode (`local_trusted`)
# refuses a non-loopback bind, so without `authenticated`+`private` the server
# aborts with "local_trusted requires server.bind=loopback". HOME=/paperclip
# points writable state at the mounted volume. Operator supplies DATABASE_URL,
# BETTER_AUTH_SECRET, PAPERCLIP_AGENT_JWT_SECRET, PAPERCLIP_PUBLIC_URL at runtime.
ENV NODE_ENV=production \
    HOME=/paperclip \
    PAPERCLIP_HOME=/paperclip \
    PAPERCLIP_CONFIG=/paperclip/instances/default/config.json \
    PAPERCLIP_INSTANCE_ID=default \
    HOST=0.0.0.0 \
    PORT=3100 \
    SERVE_UI=true \
    PAPERCLIP_DEPLOYMENT_MODE=authenticated \
    PAPERCLIP_DEPLOYMENT_EXPOSURE=private

EXPOSE 3100

VOLUME ["/paperclip"]

# FG-031: self-healthcheck via /hc against the dashboard root.
HEALTHCHECK --interval=30s --timeout=5s --start-period=40s --retries=5 \
  CMD ["/hc", "-t", "3", "http://127.0.0.1:3100/"]

ENTRYPOINT ["/usr/bin/dumb-init", "--"]
# Upstream's production entry: the self-contained server runtime bundle.
# WORKDIR is /app, the server package lives at /app/server.
CMD ["node", "server/dist-runtime/index.mjs"]
