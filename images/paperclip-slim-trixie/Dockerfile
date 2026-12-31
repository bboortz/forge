# syntax=docker/dockerfile:1.7
#
# FG-099: paperclip-slim-trixie — the LEAN CORE Paperclip control plane + PWA
# dashboard: control plane + UI + native Runner, WITHOUT the bundled agent-CLI
# extras (codex / claude-agent-sdk / copilot / opencode / ...). This is the
# default: Paperclip is driven over the HTTP adapter (→ Hermes), so the
# local-CLI adapters aren't needed day-to-day. Operators who want them use
# paperclip-full-trixie (same image + the extras).
#
# Built FROM SOURCE (build.from-node-source) as a dual-builder:
#   - builder/rust-trixie compiles the native Runner (FG-099 — replaces
#     FG-098's in-image rustup download)
#   - builder/node-trixie runs the pnpm/Turbo build
#   - runtime is base/node-slim-trixie
#
# Shell + apt KEPT at runtime (slim contract). Runs nonroot (uid 65532).
# Dropping the agent-CLI extras brings this back under the normal publish cap.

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
FROM ${BUILDER_RUST_REF} AS rust-toolchain

# --- Stage 1: Node builder (pnpm install + build + prune extras + SBOM) ------
FROM ${BUILDER_NODE_REF} AS builder

ARG PAPERCLIP_VERSION
# hadolint ignore=DL3064
ARG GITHUB_TOKEN

# Build at /app (NOT /src): the server runtime bundle bakes ABSOLUTE paths to
# externalized native deps, so the build dir must equal the runtime dir.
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
# in-image rustup install). The node builder ships g++/make as the C linker.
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

# Prune to production dependencies (drops storybook, turbo, playwright and the
# other devDeps; one vitest stays, better-auth names it as an optional peer).
# - CI=true: pnpm asks before it purges node_modules; without a TTY it gets no
#   answer and exits 0 WITHOUT pruning (issue #274).
# - modules-cache-max-age=0: pnpm only unlinks dropped packages and keeps their
#   files in node_modules/.pnpm for 7 days, so they were published (FG-111).
# The guard looks at the files: pnpm's own state said "pruned" in both cases.
RUN set -eux; \
    CI=true pnpm install --prod --frozen-lockfile --ignore-scripts \
      --config.modules-cache-max-age=0; \
    left="$(find node_modules/.pnpm -maxdepth 1 \
      \( -name 'storybook@*' -o -name 'turbo@*' -o -name '@playwright+test@*' \))"; \
    if [ -n "${left}" ]; then echo "dev packages left: ${left}" >&2; exit 1; fi

# FG-111: name the release. The source has a placeholder version (0.3.1) that
# upstream replaces when it publishes; with it, scanners report advisories that
# this release has long fixed. .paperclip-build-version is what the server
# reads when there is no .git. After the last pnpm call, so the lockfile fits.
RUN set -eux; \
    version="$(sed 's/^v//' /tmp/target-ref)"; \
    placeholder="$(jq -r .version server/package.json)"; \
    git ls-files -z '*package.json' \
      | xargs -0 grep -lF "\"version\": \"${placeholder}\"" \
      | xargs sed -i "0,/\"version\": \"${placeholder}\"/s//\"version\": \"${version}\"/"; \
    echo "${version}" > .paperclip-build-version; \
    for p in server cli; do test "$(jq -r .version "${p}/package.json")" = "${version}"; done

# Trim cruft before the runtime COPY.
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

# FG-099 CORE PRUNE — the paperclip-slim ↔ paperclip-full difference. Drop the
# large bundled agent-CLI binary packages (spawned lazily by the local-CLI
# adapters, which paperclip-slim intentionally doesn't ship). The server
# runtime bundle is already built (above); these packages are spawned, not
# statically imported, so removing them keeps the server booting + serving.
# The smoke `smoke_no_agent_cli_extras.sh` asserts they're gone; the FG-099
# acceptance test asserts the server still serves :3100.
# Only the large, spawned-as-CLI binary packages are pruned — these are NOT
# statically imported by server/dist-runtime (verified: the bundle references
# @cursor/sdk by path, so that one STAYS; codex/claude-agent-sdk/copilot/
# opencode are spawned lazily and boot doesn't import them).
RUN set -eux; \
    find /app/node_modules/.pnpm -maxdepth 1 -type d \
      \( -name '@openai+codex@*' -o -name '@openai+codex-*' \
         -o -name '@anthropic-ai+claude-agent-sdk*' \
         -o -name '@github+copilot*' \
         -o -name 'opencode@*' -o -name 'opencode-*' -o -name 'opencode-ai@*' \) \
      -prune -exec rm -rf {} + 2>/dev/null || true

# SBOM — dpkg (base) + npm (node_modules graph) + cargo (Runner crate).
# Catalog what is INSTALLED, not what the lockfiles declare: lockfiles list
# every devDep / workspace-tool package whether installed or not. A dir: scan
# reads npm packages from lockfiles only by default, so with them excluded the
# installed-package cataloger must be enabled explicitly (else 117 of ~1400
# installed packages are seen).
RUN syft scan dir:/app/ --exclude '**/pnpm-lock.yaml' --exclude '**/package-lock.json' \
      --select-catalogers '+javascript-package-cataloger' \
      -o cyclonedx-json > /sbom.json

# --- Stage 2: runtime (forge-rooted base/node-slim-trixie) -------------------
FROM ${BASE_NODE_SLIM_REF}

ARG GIT_SHA=unknown
ARG BUILD_TIMESTAMP=unknown

USER 0
LABEL org.opencontainers.image.source="https://github.com/bboortz/forge"
LABEL org.opencontainers.image.licenses="MIT"
LABEL org.opencontainers.image.description="Minimal, continuously patched Paperclip control plane + PWA dashboard — LEAN CORE (no bundled agent-CLI extras; slim-trixie, shell + apt kept). Built from paperclipai/paperclip source; native Runner compiled on builder/rust-trixie. For the local-CLI adapters, use paperclip-full-trixie."
LABEL org.opencontainers.image.revision="${GIT_SHA}"
LABEL org.opencontainers.image.created="${BUILD_TIMESTAMP}"

COPY sid-pins/ /etc/apt/preferences.d/

# python3 for the Python-CLI integration surface (kept even in core — small).
# hadolint ignore=DL3008
RUN set -eux; \
    apt-get update; \
    apt-get -y --no-install-recommends install python3; \
    rm -rf /var/lib/apt/lists/*

COPY --from=builder /app /app
COPY --from=builder /sbom.json /sbom.json
# FG-031: /hc from the pinned hc image.
COPY --from=hc /hc /hc

RUN set -eux; \
    mkdir -p /paperclip; \
    chown -R 65532:65532 /app /paperclip

WORKDIR /app
USER 65532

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

HEALTHCHECK --interval=30s --timeout=5s --start-period=40s --retries=5 \
  CMD ["/hc", "-t", "3", "http://127.0.0.1:3100/"]

ENTRYPOINT ["/usr/bin/dumb-init", "--"]
CMD ["node", "server/dist-runtime/index.mjs"]
