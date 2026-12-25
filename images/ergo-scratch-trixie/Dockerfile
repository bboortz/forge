# syntax=docker/dockerfile:1.7
#
# FG-110: Ergo IRC server FROM scratch, built from upstream Go source on
# builder/go-trixie. Static binary (CGO off), no shell.
#
# Paths match ghcr.io/ergochat/ergo (/ircd-bin/{ergo,default.yaml,languages},
# state in /ircd) so existing deployments keep their mounts and config.
# Upstream's run.sh needs a shell and is not shipped: it wrote a config with a
# random oper password on first start. Here the operator supplies
# /ircd/ircd.yaml; `defaultconfig`, `genpasswd` and `mkcerts` help create it.

ARG SCRATCH_BASE_REF=ghcr.io/bboortz/base/scratch-trixie:latest
ARG BUILDER_GO_REF=ghcr.io/bboortz/builder/go-trixie:latest
ARG HC_REF=ghcr.io/bboortz/hc:0.1.0
# Pinned, not latest: a new release may upgrade the /ircd/ircd.db schema, which
# can't be undone by going back to an older image. Tracked by
# `make check-versions` (FG-104); bump `tag:` in image.yaml with the minor.
ARG ERGO_VERSION=v2.19.1

# --- Stage 0: baseline reference ---------------------------------------------
FROM ${SCRATCH_BASE_REF} AS scratch_base

# --- Stage 0b: hc binary source (FG-031) -------------------------------------
FROM ${HC_REF} AS hc

# --- Stage 1: Go builder -----------------------------------------------------
FROM ${BUILDER_GO_REF} AS builder

ARG ERGO_VERSION
ARG GIT_SHA=unknown
ARG BUILD_TIMESTAMP=unknown

WORKDIR /src
RUN git clone --depth 1 --branch "${ERGO_VERSION}" \
      https://github.com/ergochat/ergo.git .

# Upstream's release tags and ldflags. Dependencies come from the vendor/
# directory in the source tree, so the compile needs no network.
# default.yaml: absolute languages path, as upstream's run.sh sets it.
# scan-baseline.json accepts Criticals that affect only golang.org/x/crypto/ssh,
# which Ergo doesn't compile in. If a release starts vendoring it, stop here and
# triage them again.
RUN set -eux; \
    test ! -e vendor/golang.org/x/crypto/ssh; \
    mkdir -p /out/ircd-bin /out/ircd; \
    CGO_ENABLED=0 go build -trimpath -tags "i18n mysql postgresql sqlite" \
      -ldflags "-s -w -X main.version=${ERGO_VERSION} -X main.commit=$(git rev-parse HEAD)" \
      -o /out/ircd-bin/ergo .; \
    cp -r languages /out/ircd-bin/languages; \
    sed 's|^    path: languages$|    path: /ircd-bin/languages|' default.yaml \
      > /out/ircd-bin/default.yaml; \
    grep -q '^    path: /ircd-bin/languages$' /out/ircd-bin/default.yaml; \
    cp ergo.motd /out/ircd/ergo.motd; \
    chown -R 65532:65532 /out/ircd; \
    chmod 0750 /out/ircd

# SBOM from the binary's Go buildinfo (modules + stdlib), not the source tree.
RUN syft scan dir:/out/ -o cyclonedx-json > /sbom.json

# --- Stage 2: runtime (scratch) -----------------------------------------------
FROM scratch AS runtime

ARG GIT_SHA=unknown
ARG BUILD_TIMESTAMP=unknown
ARG ERGO_VERSION

LABEL org.opencontainers.image.source="https://github.com/bboortz/forge"
LABEL org.opencontainers.image.licenses="Apache-2.0"
LABEL org.opencontainers.image.description="Minimal, continuously patched Ergo IRC server (FROM scratch, derives from scratch-base-trixie; built from Go source)"
LABEL org.opencontainers.image.revision="${GIT_SHA}"
LABEL org.opencontainers.image.created="${BUILD_TIMESTAMP}"
LABEL org.opencontainers.image.version="${ERGO_VERSION}"

# Baseline first, overlay on top.
# hadolint ignore=DL3067
COPY --from=scratch_base / /
COPY --from=builder /out /
COPY --from=builder /sbom.json /sbom.json
COPY --from=hc /hc /hc

# FG-009: ENV does not propagate through COPY --from. Ergo makes outbound TLS
# connections for web push and email verification.
ENV SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    SSL_CERT_DIR=/etc/ssl/certs

USER 65532:65532
WORKDIR /ircd
VOLUME ["/ircd"]
EXPOSE 6667 6697

# Needs a plaintext loopback listener on 6667, which default.yaml has. For a
# TLS-only config override with: /hc -k tls://127.0.0.1:6697
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD ["/hc", "-t", "3", "tcp://127.0.0.1:6667"]

ENTRYPOINT ["/ircd-bin/ergo"]
CMD ["run", "--conf", "/ircd/ircd.yaml"]
