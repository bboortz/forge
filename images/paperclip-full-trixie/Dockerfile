# syntax=docker/dockerfile:1.7
#
# FG-099: paperclip-full-trixie — the Paperclip control plane + PWA dashboard
# WITH the bundled agent-CLI extras (codex / claude-agent-sdk / copilot /
# opencode / googleapis / ...), for operators who use Paperclip's local-CLI
# adapters. The lean default without those extras is paperclip-slim-trixie.
#
# Built FROM SOURCE (build.from-node-source) as a dual-builder:
#   - builder/rust-trixie compiles the native Runner (FG-099 — replaces
#     FG-098's in-image rustup download)
#   - builder/node-trixie runs the pnpm/Turbo build
#   - runtime is base/node-slim-trixie
#
# Upstream (paperclipai/paperclip) is a pnpm 9.15+ / Turbo monorepo; the
# server + PWA listen on :3100. Shell + apt KEPT at runtime (slim contract).
# Runs nonroot (uid 65532). ~6.4 GB — the agent-CLI extras dominate; see the
# publish-derivatives per-image timeout in ci-branch.yml / build.yml.

ARG BUILDER_NODE_REF=ghcr.io/bboortz/builder/node-trixie:latest
ARG BUILDER_RUST_REF=ghcr.io/bboortz/builder/rust-trixie:latest
ARG BASE_NODE_SLIM_REF=ghcr.io/bboortz/base/node-slim-trixie:0.1
# FG-031: /hc for docker-native HEALTHCHECK.
ARG HC_REF=ghcr.io/bboortz/hc:0.1.0
# Track upstream's latest GitHub release (CalVer, e.g. v2026.1202.0). Empty
# default → build-time resolves via GitHub API (FG-050 pattern).
ARG PAPERCLIP_VERSION=
# Authenticated GitHub API token for the 5000/hr limit on shared CI IPs.
# hadolint ignore=DL3064
ARG GITHUB_TOKEN=

# --- Stage 0: hc source ------------------------------------------------------
FROM ${HC_REF} AS hc

# --- Stage 0b: Rust toolchain (shared forge rust builder) --------------------
# FG-099: the native Runner compiles with this toolchain during `pnpm build`.
# COPY'd into the node builder stage below — no rustup download.
FROM ${BUILDER_RUST_REF} AS rust-toolchain

# --- Stage 1: Node builder (pnpm install + build + emit SBOM) ----------------
FROM ${BUILDER_NODE_REF} AS builder

ARG PAPERCLIP_VERSION
# hadolint ignore=DL3064
ARG GITHUB_TOKEN

# Build at /app (NOT /src): the server runtime bundle bakes ABSOLUTE paths to
# externalized native deps (e.g. /app/node_modules/.pnpm/postgres@.../...), so
# the build dir must equal the runtime dir or prod `node` can't resolve them.
WORKDIR /app
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Resolve the target release tag (CalVer) + shallow-clone it.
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

# FG-099: Rust toolchain from the shared forge rust builder (replaces FG-098's
# in-image rustup install). The node builder already ships g++/make as the C
# linker for cargo. `pnpm build` compiles the Runner transitively with this.
ENV RUSTUP_HOME=/usr/local/rustup \
    CARGO_HOME=/usr/local/cargo \
    PATH=/usr/local/cargo/bin:$PATH
COPY --from=rust-toolchain /usr/local/rustup /usr/local/rustup
COPY --from=rust-toolchain /usr/local/cargo /usr/local/cargo
RUN set -eux; rustc --version; cargo --version

# Install workspace deps. corepack resolves pnpm from the repo's packageManager.
ENV NPM_CONFIG_AUDIT=false \
    NPM_CONFIG_FUND=false \
    PAPERCLIP_BUILD_RUNNER=1
RUN set -eux; \
    corepack enable; \
    pnpm install --frozen-lockfile

# Build all workspace packages (UI, plugin SDK, server, native Runner).
RUN set -eux; \
    pnpm build

# Build the server's self-contained runtime bundle (upstream's prod entry).
RUN set -eux; \
    pnpm --filter @paperclipai/server build:runtime

# Prune to production dependencies (drops storybook/turbo/vitest/the native TS
# compiler + other devDeps).
RUN set -eux; \
    pnpm install --prod --frozen-lockfile --ignore-scripts

# Trim cruft before the runtime COPY: Rust target/ (runner already vendored),
# wrong-platform optional binaries, source maps, test trees, source-only dirs.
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
LABEL org.opencontainers.image.description="Paperclip control plane + PWA dashboard WITH bundled agent-CLI extras (codex/claude-sdk/copilot/opencode/...). Built from paperclipai/paperclip source; native Runner compiled on builder/rust-trixie. For the lean default without the extras, use paperclip-slim-trixie."
LABEL org.opencontainers.image.revision="${GIT_SHA}"
LABEL org.opencontainers.image.created="${BUILD_TIMESTAMP}"

COPY sid-pins/ /etc/apt/preferences.d/

# Python-CLI integrations need python3 at runtime; base/node-slim-trixie is
# Node-only. git + openssh-client let the bundled agent CLIs do real git work
# (clone/status/diff/commit/push) against the bind-mounted host repos —
# openssh-client adds SSH-remote + known_hosts support (HTTPS remotes already
# work via the base CA bundle). FG-100.
# hadolint ignore=DL3008
RUN set -eux; \
    apt-get update; \
    apt-get -y --no-install-recommends install python3 git openssh-client; \
    rm -rf /var/lib/apt/lists/*; \
    # Host repos under the bind mount are owned by a different UID (e.g. 2001)
    # than the container's nonroot runtime user (65532); git ≥ 2.35.2 would
    # refuse them with "detected dubious ownership". '*' whitelists every repo
    # path for every user, system-wide (/etc/gitconfig, created root-owned
    # here while USER 0, readable by 65532 at runtime). FG-100.
    git config --system --add safe.directory '*'; \
    # OpenSSH's `ssh` getpwuid()s the current uid at startup and fatals with
    # "No user exists for uid 65532" when the entry is absent — the
    # base/node-slim-trixie chain ships no passwd entry for its nonroot uid.
    # Add one (home = /paperclip, the VOLUME, so ~/.ssh/known_hosts is
    # writable) so git-over-SSH (git clone git@…, git push) works. FG-100.
    if ! getent passwd 65532 >/dev/null; then \
      echo 'nonroot:x:65532:65532:nonroot:/paperclip:/usr/sbin/nologin' >> /etc/passwd; \
    fi; \
    if ! getent group 65532 >/dev/null; then \
      echo 'nonroot:x:65532:' >> /etc/group; \
    fi

COPY --from=builder /app /app
COPY --from=builder /sbom.json /sbom.json
# FG-031: /hc from the pinned hc image.
COPY --from=hc /hc /hc

RUN set -eux; \
    mkdir -p /paperclip; \
    chown -R 65532:65532 /app /paperclip

WORKDIR /app
USER 65532

# Runtime env mirrors upstream's own Dockerfile defaults + the homelab
# reference deployment. The deployment-mode pair is REQUIRED (default
# local_trusted refuses a non-loopback bind). Operator supplies DATABASE_URL,
# BETTER_AUTH_SECRET, PAPERCLIP_AGENT_JWT_SECRET, PAPERCLIP_PUBLIC_URL.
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
CMD ["node", "server/dist-runtime/index.mjs"]
