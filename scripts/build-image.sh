#!/usr/bin/env bash
# Central build driver — one entry point for every image under images/.
# Reads images/<image-dir>/image.yaml to resolve the published repo + tag,
# then runs `docker build --pull` with standard labels.
#
# Usage:
#   scripts/build-image.sh <image-dir>
#     e.g. scripts/build-image.sh python-slim-trixie
#
# Scratch variants that derive from base/scratch-trixie (FG-005 + FG-069) pass
# SCRATCH_BASE_REF as a build-arg pointing at the local baseline image,
# so the Dockerfile's `FROM ${SCRATCH_BASE_REF}` resolves to whatever
# REGISTRY produced (forge-local for local builds; ghcr.io/bboortz in CI).
#
# Env overrides:
#   REGISTRY (default: forge-local; CI sets ghcr.io/bboortz)

set -euo pipefail

IMAGE_DIR="${1:?usage: $0 <image-dir>}"
REGISTRY="${REGISTRY:-forge-local}"
ROOT="$(git rev-parse --show-toplevel)"

# shellcheck source=scripts/_image_yaml.sh disable=SC1091
. "${ROOT}/scripts/_image_yaml.sh"

SRC="${ROOT}/images/${IMAGE_DIR}"
test -d "${SRC}"                || { echo "no such image dir: ${SRC}" >&2; exit 1; }
test -f "${SRC}/image.yaml"     || { echo "${SRC}/image.yaml missing" >&2; exit 1; }

# FG-012: externally-sourced images carry their Dockerfile in an upstream repo.
# For Forge-local images, we still require a local Dockerfile here.
if image_yaml_has_source "${SRC}/image.yaml"; then
  test ! -e "${SRC}/Dockerfile" \
    || { echo "${SRC}: has both source: and Dockerfile (mutually exclusive — see FG-012)" >&2; exit 1; }
else
  test -f "${SRC}/Dockerfile"   || { echo "${SRC}/Dockerfile missing" >&2; exit 1; }
fi

# Build any depends_on first so derivatives can COPY --from= them locally.
while IFS= read -r dep; do
  [[ -z "${dep}" ]] && continue
  echo "→ dependency: ${dep}"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" "${dep}"
done < <(image_yaml_depends "${SRC}/image.yaml")

# FG-025 + FG-071: builder/python-trixie is a builder-stage dependency, not
# a scratch_base COPY-from dependency. It's not listed in image.yaml depends_on
# (to preserve the current CI publish ordering model), but it must exist
# locally before any scratch-image build. Build it on demand if any scratch
# image is being built.
_FORGE_BUILDER_DIR="${ROOT}/images/builder/python-trixie"
case "${IMAGE_DIR}" in
  builder/python-trixie|beaconry-telegram-mock|beaconry-hub|beaconry-scout|builder/go-trixie|builder/zig-trixie|builder/node-trixie|nginx-scratch-alpine)
    # FG-080: nginx-scratch-alpine's builder stage is base/alpine-3, not
    # builder/python-trixie. It doesn't need the forge Python builder.
    _needs_forge_builder=0 ;;
  pre-builder/*|mirror/*|base/debian-slim-trixie|base/ubuntu-slim-noble|base/node-slim-trixie|base/alpine-3|base/scratch-alpine-3|base/archlinux)
    # FG-066: mirror images are zero-mod passthroughs; never need the
    # builder/python-trixie builder stage.
    # FG-070: pre-builder/* are thin apt-upgrade layers; same reasoning.
    # FG-077: base/*-slim-trixie siblings are thin /hc + USER overlays on
    # their pre-builder sibling; also don't need the python builder.
    _needs_forge_builder=0 ;;
  *)
    _needs_forge_builder=1 ;;
esac
if [[ "${_needs_forge_builder}" == "1" && -d "${_FORGE_BUILDER_DIR}" ]]; then
  echo "→ builder-stage dependency: builder/python-trixie"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" builder/python-trixie
fi

# FG-046 + FG-071: builder/go-trixie is a builder-stage dependency for every
# from-Go-source image. Same pattern as builder/python-trixie above.
# Auto-build on demand when the current image's Dockerfile declares
# BUILDER_GO_REF.
_FORGE_BUILDER_GO_DIR="${ROOT}/images/builder/go-trixie"
if [[ -d "${_FORGE_BUILDER_GO_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "BUILDER_GO_REF" "${SRC}/Dockerfile"; then
  echo "→ builder-stage dependency: builder/go-trixie"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" builder/go-trixie
fi

# FG-048 + FG-071: builder/node-trixie is the Node analog — builder-stage
# dep for prometheus-scratch (dual-builder) + uptime-kuma-slim-trixie.
# Auto-build on demand when the Dockerfile declares BUILDER_NODE_REF.
_FORGE_BUILDER_NODE_DIR="${ROOT}/images/builder/node-trixie"
if [[ -d "${_FORGE_BUILDER_NODE_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "BUILDER_NODE_REF" "${SRC}/Dockerfile"; then
  echo "→ builder-stage dependency: builder/node-trixie"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" builder/node-trixie
fi

# FG-099: builder/rust-trixie is the Rust analog — builder-stage dep for
# paperclip-{slim,full}-trixie (native Runner compile). Auto-build on demand
# when the Dockerfile declares BUILDER_RUST_REF.
_FORGE_BUILDER_RUST_DIR="${ROOT}/images/builder/rust-trixie"
if [[ -d "${_FORGE_BUILDER_RUST_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "BUILDER_RUST_REF" "${SRC}/Dockerfile"; then
  echo "→ builder-stage dependency: builder/rust-trixie"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" builder/rust-trixie
fi

# FG-042: debian-slim-trixie is a runtime-base dependency for cadvisor-slim
# + ipmi-exporter-slim. Build it on demand when the Dockerfile declares
# DEBIAN_SLIM_REF.
_DEBIAN_SLIM_DIR="${ROOT}/images/pre-builder/debian-slim-trixie"
if [[ -d "${_DEBIAN_SLIM_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "DEBIAN_SLIM_REF" "${SRC}/Dockerfile"; then
  echo "→ pre-builder dependency: debian-slim-trixie"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" pre-builder/debian-slim-trixie
fi

# FG-042: python-slim-trixie is a runtime-base dependency for forge-builder-python-trixie
# (dogfood). Build it on demand when the Dockerfile declares PYTHON_SLIM_REF.
_PYTHON_SLIM_DIR="${ROOT}/images/pre-builder/python-slim-trixie"
if [[ -d "${_PYTHON_SLIM_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "PYTHON_SLIM_REF" "${SRC}/Dockerfile"; then
  echo "→ pre-builder dependency: python-slim-trixie"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" pre-builder/python-slim-trixie
fi

# FG-051: ubuntu-slim-noble is the Ubuntu pre-builder (first non-Debian
# base in the Forge fleet). Build it on demand when the Dockerfile
# declares UBUNTU_SLIM_NOBLE_REF.
_UBUNTU_SLIM_NOBLE_DIR="${ROOT}/images/pre-builder/ubuntu-slim-noble"
if [[ -d "${_UBUNTU_SLIM_NOBLE_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "UBUNTU_SLIM_NOBLE_REF" "${SRC}/Dockerfile"; then
  echo "→ pre-builder dependency: ubuntu-slim-noble"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" pre-builder/ubuntu-slim-noble
fi

# FG-061: node-slim-trixie is the Node runtime pre-builder. Build on
# demand when the Dockerfile declares NODE_SLIM_REF.
_NODE_SLIM_DIR="${ROOT}/images/pre-builder/node-slim-trixie"
if [[ -d "${_NODE_SLIM_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "NODE_SLIM_REF" "${SRC}/Dockerfile"; then
  echo "→ pre-builder dependency: node-slim-trixie"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" pre-builder/node-slim-trixie
fi

# FG-065: go-slim-trixie is the Go toolchain pre-builder. Build on
# demand when the Dockerfile declares GO_SLIM_REF (e.g. forge-builder-
# go-trixie dogfoods it).
_GO_SLIM_DIR="${ROOT}/images/pre-builder/go-slim-trixie"
if [[ -d "${_GO_SLIM_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "GO_SLIM_REF" "${SRC}/Dockerfile"; then
  echo "→ pre-builder dependency: go-slim-trixie"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" pre-builder/go-slim-trixie
fi

# FG-072: zig-slim-trixie is the Zig toolchain pre-builder. Build on
# demand when the Dockerfile declares ZIG_SLIM_REF (e.g. forge-builder-
# zig-trixie dogfoods it).
_ZIG_SLIM_DIR="${ROOT}/images/pre-builder/zig-slim-trixie"
if [[ -d "${_ZIG_SLIM_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "ZIG_SLIM_REF" "${SRC}/Dockerfile"; then
  echo "→ pre-builder dependency: zig-slim-trixie"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" pre-builder/zig-slim-trixie
fi

# FG-099: rust-slim-trixie is the Rust toolchain pre-builder. Build on demand
# when the Dockerfile declares RUST_SLIM_REF (builder/rust-trixie dogfoods it).
_RUST_SLIM_DIR="${ROOT}/images/pre-builder/rust-slim-trixie"
if [[ -d "${_RUST_SLIM_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "RUST_SLIM_REF" "${SRC}/Dockerfile"; then
  echo "→ pre-builder dependency: rust-slim-trixie"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" pre-builder/rust-slim-trixie
fi

# FG-066: mirror/syft is the forge-signed syft mirror. Build on demand
# when the Dockerfile declares SYFT_REF (e.g. all 3 forge-builders).
_MIRROR_SYFT_DIR="${ROOT}/images/mirror/syft"
if [[ -d "${_MIRROR_SYFT_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "SYFT_REF" "${SRC}/Dockerfile"; then
  echo "→ mirror dependency: mirror/syft"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" mirror/syft
fi

# FG-077: base/debian-slim-trixie, base/ubuntu-slim-noble, base/node-slim-trixie
# are L3 foundations layered on their L1 pre-builder/*-slim-trixie siblings.
# Build on demand when the consumer Dockerfile declares the corresponding
# BASE_*_REF ARG.
_BASE_DEBIAN_SLIM_DIR="${ROOT}/images/base/debian-slim-trixie"
if [[ -d "${_BASE_DEBIAN_SLIM_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "BASE_DEBIAN_SLIM_REF" "${SRC}/Dockerfile"; then
  echo "→ base dependency: base/debian-slim-trixie"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" base/debian-slim-trixie
fi
_BASE_UBUNTU_SLIM_DIR="${ROOT}/images/base/ubuntu-slim-noble"
if [[ -d "${_BASE_UBUNTU_SLIM_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "BASE_UBUNTU_SLIM_NOBLE_REF" "${SRC}/Dockerfile"; then
  echo "→ base dependency: base/ubuntu-slim-noble"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" base/ubuntu-slim-noble
fi
_BASE_NODE_SLIM_DIR="${ROOT}/images/base/node-slim-trixie"
if [[ -d "${_BASE_NODE_SLIM_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "BASE_NODE_SLIM_REF" "${SRC}/Dockerfile"; then
  echo "→ base dependency: base/node-slim-trixie"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" base/node-slim-trixie
fi

# FG-079: pre-builder/alpine-3 + base/alpine-3 on-demand builds.
_ALPINE_DIR="${ROOT}/images/pre-builder/alpine-3"
if [[ -d "${_ALPINE_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "ALPINE_REF" "${SRC}/Dockerfile"; then
  echo "→ pre-builder dependency: pre-builder/alpine-3"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" pre-builder/alpine-3
fi
_BASE_ALPINE_DIR="${ROOT}/images/base/alpine-3"
if [[ -d "${_BASE_ALPINE_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "BASE_ALPINE_REF" "${SRC}/Dockerfile"; then
  echo "→ base dependency: base/alpine-3"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" base/alpine-3
fi
# FG-080: base/scratch-alpine-3 — scratch-musl overlay.
_BASE_SCRATCH_ALPINE_DIR="${ROOT}/images/base/scratch-alpine-3"
if [[ -d "${_BASE_SCRATCH_ALPINE_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "BASE_SCRATCH_ALPINE_REF" "${SRC}/Dockerfile"; then
  echo "→ base dependency: base/scratch-alpine-3"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" base/scratch-alpine-3
fi

# FG-081: pre-builder/archlinux + base/archlinux on-demand builds.
_ARCHLINUX_DIR="${ROOT}/images/pre-builder/archlinux"
if [[ -d "${_ARCHLINUX_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "ARCHLINUX_REF" "${SRC}/Dockerfile"; then
  echo "→ pre-builder dependency: pre-builder/archlinux"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" pre-builder/archlinux
fi

# FG-095: pre-builder/php-fpm-trixie on-demand build.
_PHP_FPM_DIR="${ROOT}/images/pre-builder/php-fpm-trixie"
if [[ -d "${_PHP_FPM_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "PHP_FPM_REF" "${SRC}/Dockerfile"; then
  echo "→ pre-builder dependency: pre-builder/php-fpm-trixie"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" pre-builder/php-fpm-trixie
fi
_BASE_ARCHLINUX_DIR="${ROOT}/images/base/archlinux"
if [[ -d "${_BASE_ARCHLINUX_DIR}" && -f "${SRC}/Dockerfile" ]] \
   && grep -q "BASE_ARCHLINUX_REF" "${SRC}/Dockerfile"; then
  echo "→ base dependency: base/archlinux"
  REGISTRY="${REGISTRY}" "${BASH_SOURCE[0]}" base/archlinux
fi

REPO=$(image_yaml_repo "${SRC}/image.yaml")
TAG=$(image_yaml_get   "${SRC}/image.yaml" tag)
[[ -n "${TAG}" ]] || { echo "${SRC}/image.yaml missing required 'tag:' field" >&2; exit 1; }
IMAGE_REF="${REGISTRY}/${REPO}:${TAG}"

# FG-023: stamp-skip. Before computing the rest of the build environment,
# ask whether the inputs to this image's build have changed since the last
# successful run on this runner. If not AND the tag still exists in the
# daemon, skip docker build entirely. Daily cron (build.yml) ignores
# stamps because it does not route through this script's skip path.
STAMP_FILE="${ROOT}/.make/stamps/${IMAGE_DIR}.stamp"
if [[ "${FORGE_NO_SKIP:-0}" != "1" && -f "${STAMP_FILE}" ]]; then
  _OLD_STAMP=$(cat "${STAMP_FILE}")
  _NEW_STAMP=$(bash "${ROOT}/scripts/stamp-image.sh" "${IMAGE_DIR}")
  if [[ "${_OLD_STAMP}" == "${_NEW_STAMP}" ]] \
     && docker image inspect "${IMAGE_REF}" >/dev/null 2>&1; then
    echo "→ stamp-skip: ${IMAGE_REF} (inputs unchanged, tag present in daemon)"
    exit 0
  fi
fi

GIT_SHA="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
BUILD_TIMESTAMP="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# Supply SCRATCH_BASE_REF so scratch derivatives build against our locally-
# produced baseline instead of attempting to pull from GHCR. Baseline tag
# is resolved dynamically from images/base/scratch-trixie/image.yaml so
# future bumps (0.1 → 0.2 → …) don't require script edits.
_BASELINE_YAML="${ROOT}/images/base/scratch-trixie/image.yaml"
if [[ -f "${_BASELINE_YAML}" ]]; then
  _BASELINE_TAG=$(image_yaml_get "${_BASELINE_YAML}" tag)
else
  _BASELINE_TAG="latest"
fi
SCRATCH_BASE_REF="${REGISTRY}/base/scratch-trixie:${_BASELINE_TAG}"

# FG-025 + FG-071: resolve BUILDER_PYTHON_REF the same way — prefer the local
# tag if present (we just built it above), else fall back to GHCR.
_BUILDER_YAML="${ROOT}/images/builder/python-trixie/image.yaml"
if [[ -f "${_BUILDER_YAML}" ]]; then
  _BUILDER_TAG=$(image_yaml_get "${_BUILDER_YAML}" tag)
else
  _BUILDER_TAG="latest"
fi
BUILDER_PYTHON_REF="${REGISTRY}/builder/python-trixie:${_BUILDER_TAG}"
if ! docker image inspect "${BUILDER_PYTHON_REF}" >/dev/null 2>&1; then
  BUILDER_PYTHON_REF="ghcr.io/bboortz/builder/python-trixie:${_BUILDER_TAG}"
fi

# FG-046 + FG-071: same for BUILDER_GO_REF.
_BUILDER_GO_YAML="${ROOT}/images/builder/go-trixie/image.yaml"
if [[ -f "${_BUILDER_GO_YAML}" ]]; then
  _BUILDER_GO_TAG=$(image_yaml_get "${_BUILDER_GO_YAML}" tag)
else
  _BUILDER_GO_TAG="latest"
fi
BUILDER_GO_REF="${REGISTRY}/builder/go-trixie:${_BUILDER_GO_TAG}"
if ! docker image inspect "${BUILDER_GO_REF}" >/dev/null 2>&1; then
  BUILDER_GO_REF="ghcr.io/bboortz/builder/go-trixie:${_BUILDER_GO_TAG}"
fi

# FG-048 + FG-071: same for BUILDER_NODE_REF.
_BUILDER_NODE_YAML="${ROOT}/images/builder/node-trixie/image.yaml"
if [[ -f "${_BUILDER_NODE_YAML}" ]]; then
  _BUILDER_NODE_TAG=$(image_yaml_get "${_BUILDER_NODE_YAML}" tag)
else
  _BUILDER_NODE_TAG="latest"
fi
BUILDER_NODE_REF="${REGISTRY}/builder/node-trixie:${_BUILDER_NODE_TAG}"
if ! docker image inspect "${BUILDER_NODE_REF}" >/dev/null 2>&1; then
  BUILDER_NODE_REF="ghcr.io/bboortz/builder/node-trixie:${_BUILDER_NODE_TAG}"
fi

# FG-099: same for BUILDER_RUST_REF.
_BUILDER_RUST_YAML="${ROOT}/images/builder/rust-trixie/image.yaml"
if [[ -f "${_BUILDER_RUST_YAML}" ]]; then
  _BUILDER_RUST_TAG=$(image_yaml_get "${_BUILDER_RUST_YAML}" tag)
else
  _BUILDER_RUST_TAG="latest"
fi
BUILDER_RUST_REF="${REGISTRY}/builder/rust-trixie:${_BUILDER_RUST_TAG}"
if ! docker image inspect "${BUILDER_RUST_REF}" >/dev/null 2>&1; then
  BUILDER_RUST_REF="ghcr.io/bboortz/builder/rust-trixie:${_BUILDER_RUST_TAG}"
fi

# FG-042: DEBIAN_SLIM_REF — forge-rooted Debian slim base for
# cadvisor-slim + ipmi-exporter-slim runtime stages.
_DEBIAN_SLIM_YAML="${ROOT}/images/pre-builder/debian-slim-trixie/image.yaml"
if [[ -f "${_DEBIAN_SLIM_YAML}" ]]; then
  _DEBIAN_SLIM_TAG=$(image_yaml_get "${_DEBIAN_SLIM_YAML}" tag)
else
  _DEBIAN_SLIM_TAG="latest"
fi
DEBIAN_SLIM_REF="${REGISTRY}/pre-builder/debian-slim-trixie:${_DEBIAN_SLIM_TAG}"
if ! docker image inspect "${DEBIAN_SLIM_REF}" >/dev/null 2>&1; then
  DEBIAN_SLIM_REF="ghcr.io/bboortz/pre-builder/debian-slim-trixie:${_DEBIAN_SLIM_TAG}"
fi

# FG-042: PYTHON_SLIM_REF — forge-rooted Python slim base that
# forge-builder-python-trixie now FROMs (dogfood).
_PYTHON_SLIM_YAML="${ROOT}/images/pre-builder/python-slim-trixie/image.yaml"
if [[ -f "${_PYTHON_SLIM_YAML}" ]]; then
  _PYTHON_SLIM_TAG=$(image_yaml_get "${_PYTHON_SLIM_YAML}" tag)
else
  _PYTHON_SLIM_TAG="latest"
fi
PYTHON_SLIM_REF="${REGISTRY}/pre-builder/python-slim-trixie:${_PYTHON_SLIM_TAG}"
if ! docker image inspect "${PYTHON_SLIM_REF}" >/dev/null 2>&1; then
  PYTHON_SLIM_REF="ghcr.io/bboortz/pre-builder/python-slim-trixie:${_PYTHON_SLIM_TAG}"
fi

# FG-051: UBUNTU_SLIM_NOBLE_REF — Forge's first Ubuntu pre-builder.
_UBUNTU_SLIM_NOBLE_YAML="${ROOT}/images/pre-builder/ubuntu-slim-noble/image.yaml"
if [[ -f "${_UBUNTU_SLIM_NOBLE_YAML}" ]]; then
  _UBUNTU_SLIM_NOBLE_TAG=$(image_yaml_get "${_UBUNTU_SLIM_NOBLE_YAML}" tag)
else
  _UBUNTU_SLIM_NOBLE_TAG="24.04"
fi
UBUNTU_SLIM_NOBLE_REF="${REGISTRY}/pre-builder/ubuntu-slim-noble:${_UBUNTU_SLIM_NOBLE_TAG}"
if ! docker image inspect "${UBUNTU_SLIM_NOBLE_REF}" >/dev/null 2>&1; then
  UBUNTU_SLIM_NOBLE_REF="ghcr.io/bboortz/pre-builder/ubuntu-slim-noble:${_UBUNTU_SLIM_NOBLE_TAG}"
fi

# FG-061: NODE_SLIM_REF — Forge-rooted Node runtime pre-builder.
_NODE_SLIM_YAML="${ROOT}/images/pre-builder/node-slim-trixie/image.yaml"
if [[ -f "${_NODE_SLIM_YAML}" ]]; then
  _NODE_SLIM_TAG=$(image_yaml_get "${_NODE_SLIM_YAML}" tag)
else
  _NODE_SLIM_TAG="latest"
fi
NODE_SLIM_REF="${REGISTRY}/pre-builder/node-slim-trixie:${_NODE_SLIM_TAG}"
if ! docker image inspect "${NODE_SLIM_REF}" >/dev/null 2>&1; then
  NODE_SLIM_REF="ghcr.io/bboortz/pre-builder/node-slim-trixie:${_NODE_SLIM_TAG}"
fi

# FG-099: RUST_SLIM_REF — Forge-rooted Rust toolchain pre-builder.
_RUST_SLIM_YAML="${ROOT}/images/pre-builder/rust-slim-trixie/image.yaml"
if [[ -f "${_RUST_SLIM_YAML}" ]]; then
  _RUST_SLIM_TAG=$(image_yaml_get "${_RUST_SLIM_YAML}" tag)
else
  _RUST_SLIM_TAG="latest"
fi
RUST_SLIM_REF="${REGISTRY}/pre-builder/rust-slim-trixie:${_RUST_SLIM_TAG}"
if ! docker image inspect "${RUST_SLIM_REF}" >/dev/null 2>&1; then
  RUST_SLIM_REF="ghcr.io/bboortz/pre-builder/rust-slim-trixie:${_RUST_SLIM_TAG}"
fi

# FG-065: GO_SLIM_REF — Forge-rooted Go toolchain pre-builder.
_GO_SLIM_YAML="${ROOT}/images/pre-builder/go-slim-trixie/image.yaml"
if [[ -f "${_GO_SLIM_YAML}" ]]; then
  _GO_SLIM_TAG=$(image_yaml_get "${_GO_SLIM_YAML}" tag)
else
  _GO_SLIM_TAG="latest"
fi
GO_SLIM_REF="${REGISTRY}/pre-builder/go-slim-trixie:${_GO_SLIM_TAG}"
if ! docker image inspect "${GO_SLIM_REF}" >/dev/null 2>&1; then
  GO_SLIM_REF="ghcr.io/bboortz/pre-builder/go-slim-trixie:${_GO_SLIM_TAG}"
fi

# FG-072: ZIG_SLIM_REF — Forge-rooted Zig toolchain pre-builder.
_ZIG_SLIM_YAML="${ROOT}/images/pre-builder/zig-slim-trixie/image.yaml"
if [[ -f "${_ZIG_SLIM_YAML}" ]]; then
  _ZIG_SLIM_TAG=$(image_yaml_get "${_ZIG_SLIM_YAML}" tag)
else
  _ZIG_SLIM_TAG="latest"
fi
ZIG_SLIM_REF="${REGISTRY}/pre-builder/zig-slim-trixie:${_ZIG_SLIM_TAG}"
if ! docker image inspect "${ZIG_SLIM_REF}" >/dev/null 2>&1; then
  ZIG_SLIM_REF="ghcr.io/bboortz/pre-builder/zig-slim-trixie:${_ZIG_SLIM_TAG}"
fi

# FG-066: SYFT_REF — Forge-signed mirror of anchore/syft. Nested repo
# path under ghcr.io/bboortz/mirror/syft; mirror shape enforced by
# verify-dockerfile-conformance.py Rule 10.
_SYFT_YAML="${ROOT}/images/mirror/syft/image.yaml"
if [[ -f "${_SYFT_YAML}" ]]; then
  _SYFT_TAG=$(image_yaml_get "${_SYFT_YAML}" tag)
else
  _SYFT_TAG="latest"
fi
SYFT_REF="${REGISTRY}/mirror/syft:${_SYFT_TAG}"
if ! docker image inspect "${SYFT_REF}" >/dev/null 2>&1; then
  SYFT_REF="ghcr.io/bboortz/mirror/syft:${_SYFT_TAG}"
fi

# FG-031: resolve HC_REF the same way for images whose Dockerfile declares
# ARG HC_REF (healthy-scratch-trixie + any image embedding /hc per FG-031).
# Prefer forge-local/hc:0.1.0 if present (set up for local dev); else fall
# back to the upstream published image ghcr.io/bboortz/hc:0.1.0.
HC_REF="${REGISTRY}/hc:0.1.0"
if ! docker image inspect "${HC_REF}" >/dev/null 2>&1; then
  HC_REF="ghcr.io/bboortz/hc:0.1.0"
fi

# FG-077: BASE_DEBIAN_SLIM_REF — forge-rooted L3 base layered on pre-builder/
# debian-slim-trixie with /hc + USER 65532 (public API surface).
_BASE_DEBIAN_SLIM_YAML="${ROOT}/images/base/debian-slim-trixie/image.yaml"
if [[ -f "${_BASE_DEBIAN_SLIM_YAML}" ]]; then
  _BASE_DEBIAN_SLIM_TAG=$(image_yaml_get "${_BASE_DEBIAN_SLIM_YAML}" tag)
else
  _BASE_DEBIAN_SLIM_TAG="latest"
fi
BASE_DEBIAN_SLIM_REF="${REGISTRY}/base/debian-slim-trixie:${_BASE_DEBIAN_SLIM_TAG}"
if ! docker image inspect "${BASE_DEBIAN_SLIM_REF}" >/dev/null 2>&1; then
  BASE_DEBIAN_SLIM_REF="ghcr.io/bboortz/base/debian-slim-trixie:${_BASE_DEBIAN_SLIM_TAG}"
fi

# FG-077: BASE_UBUNTU_SLIM_NOBLE_REF — L3 Ubuntu foundation.
_BASE_UBUNTU_SLIM_YAML="${ROOT}/images/base/ubuntu-slim-noble/image.yaml"
if [[ -f "${_BASE_UBUNTU_SLIM_YAML}" ]]; then
  _BASE_UBUNTU_SLIM_TAG=$(image_yaml_get "${_BASE_UBUNTU_SLIM_YAML}" tag)
else
  _BASE_UBUNTU_SLIM_TAG="latest"
fi
BASE_UBUNTU_SLIM_NOBLE_REF="${REGISTRY}/base/ubuntu-slim-noble:${_BASE_UBUNTU_SLIM_TAG}"
if ! docker image inspect "${BASE_UBUNTU_SLIM_NOBLE_REF}" >/dev/null 2>&1; then
  BASE_UBUNTU_SLIM_NOBLE_REF="ghcr.io/bboortz/base/ubuntu-slim-noble:${_BASE_UBUNTU_SLIM_TAG}"
fi

# FG-077: BASE_NODE_SLIM_REF — L3 Node foundation.
_BASE_NODE_SLIM_YAML="${ROOT}/images/base/node-slim-trixie/image.yaml"
if [[ -f "${_BASE_NODE_SLIM_YAML}" ]]; then
  _BASE_NODE_SLIM_TAG=$(image_yaml_get "${_BASE_NODE_SLIM_YAML}" tag)
else
  _BASE_NODE_SLIM_TAG="latest"
fi
BASE_NODE_SLIM_REF="${REGISTRY}/base/node-slim-trixie:${_BASE_NODE_SLIM_TAG}"
if ! docker image inspect "${BASE_NODE_SLIM_REF}" >/dev/null 2>&1; then
  BASE_NODE_SLIM_REF="ghcr.io/bboortz/base/node-slim-trixie:${_BASE_NODE_SLIM_TAG}"
fi

# FG-079: ALPINE_REF — L1 Alpine pre-builder (internal).
_ALPINE_YAML="${ROOT}/images/pre-builder/alpine-3/image.yaml"
if [[ -f "${_ALPINE_YAML}" ]]; then
  _ALPINE_TAG=$(image_yaml_get "${_ALPINE_YAML}" tag)
else
  _ALPINE_TAG="3"
fi
ALPINE_REF="${REGISTRY}/pre-builder/alpine-3:${_ALPINE_TAG}"
if ! docker image inspect "${ALPINE_REF}" >/dev/null 2>&1; then
  ALPINE_REF="ghcr.io/bboortz/pre-builder/alpine-3:${_ALPINE_TAG}"
fi

# FG-079: BASE_ALPINE_REF — L3 Alpine foundation (public API).
_BASE_ALPINE_YAML="${ROOT}/images/base/alpine-3/image.yaml"
if [[ -f "${_BASE_ALPINE_YAML}" ]]; then
  _BASE_ALPINE_TAG=$(image_yaml_get "${_BASE_ALPINE_YAML}" tag)
else
  _BASE_ALPINE_TAG="3"
fi
BASE_ALPINE_REF="${REGISTRY}/base/alpine-3:${_BASE_ALPINE_TAG}"
if ! docker image inspect "${BASE_ALPINE_REF}" >/dev/null 2>&1; then
  BASE_ALPINE_REF="ghcr.io/bboortz/base/alpine-3:${_BASE_ALPINE_TAG}"
fi

# FG-080: BASE_SCRATCH_ALPINE_REF — L3 scratch-musl overlay.
_BASE_SCRATCH_ALPINE_YAML="${ROOT}/images/base/scratch-alpine-3/image.yaml"
if [[ -f "${_BASE_SCRATCH_ALPINE_YAML}" ]]; then
  _BASE_SCRATCH_ALPINE_TAG=$(image_yaml_get "${_BASE_SCRATCH_ALPINE_YAML}" tag)
else
  _BASE_SCRATCH_ALPINE_TAG="3"
fi
BASE_SCRATCH_ALPINE_REF="${REGISTRY}/base/scratch-alpine-3:${_BASE_SCRATCH_ALPINE_TAG}"
if ! docker image inspect "${BASE_SCRATCH_ALPINE_REF}" >/dev/null 2>&1; then
  BASE_SCRATCH_ALPINE_REF="ghcr.io/bboortz/base/scratch-alpine-3:${_BASE_SCRATCH_ALPINE_TAG}"
fi

# FG-081: ARCHLINUX_REF — L1 Arch Linux pre-builder (internal).
_ARCHLINUX_YAML="${ROOT}/images/pre-builder/archlinux/image.yaml"
if [[ -f "${_ARCHLINUX_YAML}" ]]; then
  _ARCHLINUX_TAG=$(image_yaml_get "${_ARCHLINUX_YAML}" tag)
else
  _ARCHLINUX_TAG="latest"
fi
ARCHLINUX_REF="${REGISTRY}/pre-builder/archlinux:${_ARCHLINUX_TAG}"
if ! docker image inspect "${ARCHLINUX_REF}" >/dev/null 2>&1; then
  ARCHLINUX_REF="ghcr.io/bboortz/pre-builder/archlinux:${_ARCHLINUX_TAG}"
fi

# FG-081: BASE_ARCHLINUX_REF — L3 Arch Linux foundation (public API).
_BASE_ARCHLINUX_YAML="${ROOT}/images/base/archlinux/image.yaml"
if [[ -f "${_BASE_ARCHLINUX_YAML}" ]]; then
  _BASE_ARCHLINUX_TAG=$(image_yaml_get "${_BASE_ARCHLINUX_YAML}" tag)
else
  _BASE_ARCHLINUX_TAG="latest"
fi
BASE_ARCHLINUX_REF="${REGISTRY}/base/archlinux:${_BASE_ARCHLINUX_TAG}"
if ! docker image inspect "${BASE_ARCHLINUX_REF}" >/dev/null 2>&1; then
  BASE_ARCHLINUX_REF="ghcr.io/bboortz/base/archlinux:${_BASE_ARCHLINUX_TAG}"
fi

# FG-095: PHP_FPM_REF — forge-rooted PHP 8.3 FPM pre-builder (runtime-only
# ecosystem anchor; see memory/design-decisions.md).
_PHP_FPM_YAML="${ROOT}/images/pre-builder/php-fpm-trixie/image.yaml"
if [[ -f "${_PHP_FPM_YAML}" ]]; then
  _PHP_FPM_TAG=$(image_yaml_get "${_PHP_FPM_YAML}" tag)
else
  _PHP_FPM_TAG="latest"
fi
PHP_FPM_REF="${REGISTRY}/pre-builder/php-fpm-trixie:${_PHP_FPM_TAG}"
if ! docker image inspect "${PHP_FPM_REF}" >/dev/null 2>&1; then
  PHP_FPM_REF="ghcr.io/bboortz/pre-builder/php-fpm-trixie:${_PHP_FPM_TAG}"
fi

PULL_FLAG="--pull"
# Drop --pull if either referenced base is a daemon-only forge-local tag —
# docker build --pull tries to resolve it from a registry and aborts with
# "pull access denied" because forge-local isn't a real registry.
if docker image inspect "${SCRATCH_BASE_REF}" >/dev/null 2>&1; then
  PULL_FLAG=""
else
  SCRATCH_BASE_REF="ghcr.io/bboortz/base/scratch-trixie:latest"
fi
# FG-025: same guard for BUILDER_PYTHON_REF. When it's forge-local/... we must
# drop --pull regardless of SCRATCH_BASE_REF.
if [[ "${BUILDER_PYTHON_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-046: same guard for BUILDER_GO_REF.
if [[ "${BUILDER_GO_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-048: same guard for BUILDER_NODE_REF.
if [[ "${BUILDER_NODE_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-042: same guards for DEBIAN_SLIM_REF + PYTHON_SLIM_REF.
if [[ "${DEBIAN_SLIM_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
if [[ "${PYTHON_SLIM_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-051: same guard for UBUNTU_SLIM_NOBLE_REF.
if [[ "${UBUNTU_SLIM_NOBLE_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-061: same guard for NODE_SLIM_REF.
if [[ "${NODE_SLIM_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-065: same guard for GO_SLIM_REF.
if [[ "${GO_SLIM_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-072: same guard for ZIG_SLIM_REF.
if [[ "${ZIG_SLIM_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-099: same guards for RUST_SLIM_REF + BUILDER_RUST_REF.
if [[ "${RUST_SLIM_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
if [[ "${BUILDER_RUST_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-066: same guard for SYFT_REF.
if [[ "${SYFT_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-031: same guard for HC_REF — forge-local/hc:0.1.0 isn't a real registry.
if [[ "${HC_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-077: same guard for BASE_DEBIAN_SLIM_REF + BASE_UBUNTU_SLIM_NOBLE_REF +
# BASE_NODE_SLIM_REF.
if [[ "${BASE_DEBIAN_SLIM_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
if [[ "${BASE_UBUNTU_SLIM_NOBLE_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
if [[ "${BASE_NODE_SLIM_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-079: same guards for ALPINE_REF + BASE_ALPINE_REF.
if [[ "${ALPINE_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
if [[ "${BASE_ALPINE_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-080: same guard for BASE_SCRATCH_ALPINE_REF.
if [[ "${BASE_SCRATCH_ALPINE_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-081: same guards for ARCHLINUX_REF + BASE_ARCHLINUX_REF.
if [[ "${ARCHLINUX_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
if [[ "${BASE_ARCHLINUX_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi
# FG-095: same guard for PHP_FPM_REF.
if [[ "${PHP_FPM_REF}" == forge-local/* ]]; then
  PULL_FLAG=""
fi

# FG-012: resolve the build context + Dockerfile. For Forge-local images,
# both live under images/<dir>/ (current behavior). For externally-sourced
# images, clone the upstream repo at the pinned ref and build there.
BUILD_CONTEXT="${SRC}"
BUILD_DOCKERFILE="${SRC}/Dockerfile"
RESOLVED_SHA="${GIT_SHA}"
CLONE_DIR=""

# Network git calls against upstream source repos: hard-cap each attempt
# (otherwise a stalled TCP connect to github.com burns curl's 300 s default
# and fails the whole build — ci-nightly 2026-12-19) and retry with backoff.
git_net() {
  local attempt
  for attempt in 1 2 3; do
    if timeout "${GIT_NET_TIMEOUT:-180}" git "$@"; then
      return 0
    fi
    [[ ${attempt} -lt 3 ]] || break
    echo "  (upstream git attempt ${attempt}/3 failed; retrying in $((attempt * 15))s)" >&2
    sleep $((attempt * 15))
  done
  return 1
}

if image_yaml_has_source "${SRC}/image.yaml"; then
  SRC_GIT=$(image_yaml_source_git "${SRC}/image.yaml")
  SRC_REF=$(image_yaml_source_ref "${SRC}/image.yaml")
  SRC_DOCKERFILE=$(image_yaml_source_dockerfile "${SRC}/image.yaml")
  SRC_CONTEXT=$(image_yaml_source_context "${SRC}/image.yaml")
  [[ -n "${SRC_REF}" ]] || { echo "${SRC}/image.yaml: source.ref is empty" >&2; exit 1; }

  CLONE_DIR=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '${CLONE_DIR}'" EXIT
  echo "→ cloning ${SRC_GIT} @ ${SRC_REF}"

  # Try shallow fetch-by-ref first (works for SHAs reachable from tips, tags,
  # branches, and the `latest` keyword which resolves to HEAD). Fall back to
  # a full clone + checkout when the server rejects fetch-by-sha for commits
  # not on an advertised ref.
  if [[ "${SRC_REF}" == "latest" ]]; then
    git -C "${CLONE_DIR}" init -q
    git -C "${CLONE_DIR}" remote add origin "${SRC_GIT}"
    git_net -C "${CLONE_DIR}" fetch -q --depth=1 origin HEAD
    git -C "${CLONE_DIR}" checkout -q FETCH_HEAD
  else
    git -C "${CLONE_DIR}" init -q
    git -C "${CLONE_DIR}" remote add origin "${SRC_GIT}"
    # Single bounded attempt: a rejection here is the normal signal for the
    # full-fetch fallback below, which retries on network failure.
    if timeout "${GIT_NET_TIMEOUT:-180}" git -C "${CLONE_DIR}" fetch -q --depth=1 origin "${SRC_REF}" 2>/dev/null; then
      git -C "${CLONE_DIR}" checkout -q FETCH_HEAD
    else
      echo "  (shallow fetch rejected; falling back to full clone)"
      rm -rf "${CLONE_DIR}"
      CLONE_DIR=$(mktemp -d)
      # shellcheck disable=SC2064
      trap "rm -rf '${CLONE_DIR}'" EXIT
      git -C "${CLONE_DIR}" init -q
      git -C "${CLONE_DIR}" remote add origin "${SRC_GIT}"
      git_net -C "${CLONE_DIR}" fetch -q --tags origin
      git -C "${CLONE_DIR}" checkout -q "${SRC_REF}"
    fi
  fi

  RESOLVED_SHA=$(git -C "${CLONE_DIR}" rev-parse HEAD)
  BUILD_CONTEXT="${CLONE_DIR}/${SRC_CONTEXT}"
  BUILD_DOCKERFILE="${CLONE_DIR}/${SRC_DOCKERFILE}"

  test -d "${BUILD_CONTEXT}"     || { echo "source.context '${SRC_CONTEXT}' not found in clone" >&2; exit 1; }
  test -f "${BUILD_DOCKERFILE}"  || { echo "source.dockerfile '${SRC_DOCKERFILE}' not found in clone" >&2; exit 1; }
  echo "→ resolved ${SRC_REF} to ${RESOLVED_SHA}"
fi

# FG-012: for externally-sourced images, inject OCI labels via --label so
# the resolved sha + upstream repo end up on the image even when the
# upstream Dockerfile doesn't declare them. Forge-local Dockerfiles
# already set these via their own LABEL directives — --label would just
# override with the same value.
EXTRA_LABELS=()
if [[ -n "${CLONE_DIR}" ]]; then
  EXTRA_LABELS+=(--label "org.opencontainers.image.revision=${RESOLVED_SHA}")
  EXTRA_LABELS+=(--label "org.opencontainers.image.source=${SRC_GIT}")
  EXTRA_LABELS+=(--label "org.opencontainers.image.created=${BUILD_TIMESTAMP}")
fi

# FG-021: resolve per-image buildx cache args from env. The CI workflows set
# FORGE_CACHE_FROM_PREFIX (ghcr.io/bboortz) + FORGE_CACHE_PUSH (0 on PRs, 1
# on push-to-dev + nightly + build). Script derives per-image :buildcache
# tags so the CI YAML doesn't need per-image knowledge.
BUILDX_CACHE_FROM="${BUILDX_CACHE_FROM:-}"
BUILDX_CACHE_TO="${BUILDX_CACHE_TO:-}"
# FG-084: mirror/* images are zero-mod passthroughs (Rule 10) — no cache
# benefit possible, and buildx `ignore-error=true` does not actually
# tolerate a missing :buildcache for cache-from in current BuildKit
# versions (classified as config error, not import error). Hard-skip
# cache setup for them entirely.
if [[ -z "${BUILDX_CACHE_FROM}" && -n "${FORGE_CACHE_FROM_PREFIX:-}" && "${REPO}" != mirror/* ]]; then
  # FG-048: `ignore-error=true` tolerates first-time publish when the
  # :buildcache tag doesn't exist yet. Without this, a brand-new image
  # (e.g. forge-builder-node-trixie:0.1) + its downstream consumers
  # fail buildx with "not found" before any build starts.
  BUILDX_CACHE_FROM="type=registry,ref=${FORGE_CACHE_FROM_PREFIX}/${REPO}:buildcache,ignore-error=true"
fi
if [[ -z "${BUILDX_CACHE_TO}" && -n "${FORGE_CACHE_FROM_PREFIX:-}" && "${FORGE_CACHE_PUSH:-0}" == "1" && "${REPO}" != mirror/* ]]; then
  # ignore-error: the image is built by then, so a registry that refuses the
  # cache must not fail it (GHCR "blob unknown", publish run 52891749939).
  BUILDX_CACHE_TO="type=registry,ref=${FORGE_CACHE_FROM_PREFIX}/${REPO}:buildcache,mode=max,ignore-error=true"
fi

# FG-021 / FG-025: buildx's docker-container driver can't resolve
# `FROM forge-local/...` references (daemon-only, not reachable from the
# builder container). Fall back to classic docker build if ANY FROM
# reference this image will use resolves to a forge-local tag:
#   - SCRATCH_BASE_REF for scratch derivatives (FG-021)
#   - BUILDER_PYTHON_REF for images whose builder stage FROMs forge-builder-python-trixie (FG-025)
_HAS_LOCAL_DEP=0
if [[ "${SCRATCH_BASE_REF}" == forge-local/* ]] \
   && image_yaml_depends "${SRC}/image.yaml" | grep . >/dev/null; then
  _HAS_LOCAL_DEP=1
fi
# FG-025: check Dockerfile actually references the forge-builder FROM. Only
# images whose Dockerfile declares ARG BUILDER_PYTHON_REF trigger this.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${BUILDER_PYTHON_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "BUILDER_PYTHON_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-046: same for BUILDER_GO_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${BUILDER_GO_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "BUILDER_GO_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-048: same for BUILDER_NODE_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${BUILDER_NODE_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "BUILDER_NODE_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-042: same for DEBIAN_SLIM_REF + PYTHON_SLIM_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${DEBIAN_SLIM_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "DEBIAN_SLIM_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${PYTHON_SLIM_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "PYTHON_SLIM_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-051: same for UBUNTU_SLIM_NOBLE_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${UBUNTU_SLIM_NOBLE_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "UBUNTU_SLIM_NOBLE_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-061: same for NODE_SLIM_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${NODE_SLIM_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "NODE_SLIM_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-065: same for GO_SLIM_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${GO_SLIM_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "GO_SLIM_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-099: same for RUST_SLIM_REF + BUILDER_RUST_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${RUST_SLIM_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "RUST_SLIM_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${BUILDER_RUST_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "BUILDER_RUST_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-072: same for ZIG_SLIM_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${ZIG_SLIM_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "ZIG_SLIM_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-066: same for SYFT_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${SYFT_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "SYFT_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-077: same check for BASE_DEBIAN_SLIM_REF + BASE_UBUNTU_SLIM_NOBLE_REF
# + BASE_NODE_SLIM_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${BASE_DEBIAN_SLIM_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "BASE_DEBIAN_SLIM_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${BASE_UBUNTU_SLIM_NOBLE_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "BASE_UBUNTU_SLIM_NOBLE_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${BASE_NODE_SLIM_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "BASE_NODE_SLIM_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-079: same check for ALPINE_REF + BASE_ALPINE_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${ALPINE_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "ALPINE_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${BASE_ALPINE_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "BASE_ALPINE_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-080: same check for BASE_SCRATCH_ALPINE_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${BASE_SCRATCH_ALPINE_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "BASE_SCRATCH_ALPINE_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-081: same check for ARCHLINUX_REF + BASE_ARCHLINUX_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${ARCHLINUX_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "ARCHLINUX_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${BASE_ARCHLINUX_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "BASE_ARCHLINUX_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-095: same check for PHP_FPM_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${PHP_FPM_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "PHP_FPM_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi
# FG-031: same check for HC_REF.
if [[ "${_HAS_LOCAL_DEP}" == "0" && "${HC_REF}" == forge-local/* ]] \
   && [[ -f "${BUILD_DOCKERFILE}" ]] \
   && grep -q "HC_REF" "${BUILD_DOCKERFILE}"; then
  _HAS_LOCAL_DEP=1
fi

BUILD_CMD=(docker build)
CACHE_ARGS=()
if [[ -n "${BUILDX_CACHE_FROM}${BUILDX_CACHE_TO}" && "${_HAS_LOCAL_DEP}" == "0" ]]; then
  BUILD_CMD=(docker buildx build --load)
  [[ -n "${BUILDX_CACHE_FROM}" ]] && CACHE_ARGS+=("--cache-from=${BUILDX_CACHE_FROM}")
  [[ -n "${BUILDX_CACHE_TO}" ]]   && CACHE_ARGS+=("--cache-to=${BUILDX_CACHE_TO}")
  echo "→ buildx cache: from=${BUILDX_CACHE_FROM:-<none>} to=${BUILDX_CACHE_TO:-<none>}"
elif [[ -n "${BUILDX_CACHE_FROM}${BUILDX_CACHE_TO}" ]]; then
  echo "→ local base (SCRATCH_BASE_REF=${SCRATCH_BASE_REF}, BUILDER_PYTHON_REF=${BUILDER_PYTHON_REF}): skipping buildx cache (daemon-only FROM)"
fi

echo "→ ${BUILD_CMD[*]} ${IMAGE_REF} (dockerfile=${BUILD_DOCKERFILE}, context=${BUILD_CONTEXT}, revision=${RESOLVED_SHA})"

# Assemble args in an array so we can (a) retry on Docker Hub 429s and
# (b) drop --pull on the last attempt to fall back to the daemon cache.
BUILD_ARGS=()
[[ -n "${PULL_FLAG}" ]] && BUILD_ARGS+=("${PULL_FLAG}")
BUILD_ARGS+=(
  --build-arg GIT_SHA="${RESOLVED_SHA}"
  --build-arg BUILD_TIMESTAMP="${BUILD_TIMESTAMP}"
  --build-arg SCRATCH_BASE_REF="${SCRATCH_BASE_REF}"
  --build-arg BUILDER_PYTHON_REF="${BUILDER_PYTHON_REF}"
  --build-arg BUILDER_GO_REF="${BUILDER_GO_REF}"
  --build-arg BUILDER_NODE_REF="${BUILDER_NODE_REF}"
  --build-arg DEBIAN_SLIM_REF="${DEBIAN_SLIM_REF}"
  --build-arg PYTHON_SLIM_REF="${PYTHON_SLIM_REF}"
  --build-arg UBUNTU_SLIM_NOBLE_REF="${UBUNTU_SLIM_NOBLE_REF}"
  --build-arg NODE_SLIM_REF="${NODE_SLIM_REF}"
  --build-arg GO_SLIM_REF="${GO_SLIM_REF}"
  --build-arg ZIG_SLIM_REF="${ZIG_SLIM_REF}"
--build-arg RUST_SLIM_REF="${RUST_SLIM_REF}"
--build-arg BUILDER_RUST_REF="${BUILDER_RUST_REF}"
  --build-arg SYFT_REF="${SYFT_REF}"
  --build-arg HC_REF="${HC_REF}"
  --build-arg BASE_DEBIAN_SLIM_REF="${BASE_DEBIAN_SLIM_REF}"
  --build-arg BASE_UBUNTU_SLIM_NOBLE_REF="${BASE_UBUNTU_SLIM_NOBLE_REF}"
  --build-arg BASE_NODE_SLIM_REF="${BASE_NODE_SLIM_REF}"
  --build-arg ALPINE_REF="${ALPINE_REF}"
  --build-arg BASE_ALPINE_REF="${BASE_ALPINE_REF}"
  --build-arg BASE_SCRATCH_ALPINE_REF="${BASE_SCRATCH_ALPINE_REF}"
  --build-arg ARCHLINUX_REF="${ARCHLINUX_REF}"
  --build-arg BASE_ARCHLINUX_REF="${BASE_ARCHLINUX_REF}"
  --build-arg PHP_FPM_REF="${PHP_FPM_REF}"
  --build-arg GITHUB_TOKEN="${GITHUB_TOKEN:-}"
  "${EXTRA_LABELS[@]}"
  "${CACHE_ARGS[@]}"
  --file "${BUILD_DOCKERFILE}"
  --tag "${IMAGE_REF}"
  "${BUILD_CONTEXT}"
)

# SH-019: retry on Docker Hub HTTP 429 (sustained rate-limit when the full
# matrix cold-builds 59 images each HEADing the registry). Also retry a
# registry's own 502/503/504 on a manifest/blob request (ci-branch
# 50484231977: `HEAD .../manifests/3.14-slim-trixie: 502 Bad Gateway`).
# Matched on the registry-response line only, so every other failure still
# fails fast — we never mask bugs behind retries. Attempt 3 drops --pull so
# the daemon cache can serve the FROM image if a prior session pulled it.
_build_log=$(mktemp)
trap 'rm -f "${_build_log}"' EXIT

# FG-103: callers (acceptance tests, smart-check) send this script's stdout
# to /dev/null, so a failed build used to leave only "build failed" in the
# CI log — ci-nightly 2026-12-07/10/11 were undiagnosable. Always echo the
# tail of the build log to stderr before a failing exit.
_fail_tail() {
  echo "--- last 40 lines of docker build (${IMAGE_REF}) ---" >&2
  tail -n 40 "${_build_log}" >&2 || true
  echo "--- end docker build log ---" >&2
}

_REGISTRY_TRANSIENT_RE='429 Too Many Requests|unexpected status from (HEAD|GET) request to https://[^ ]+: (429|50[234]) '

_rc=0
for _attempt in 1 2 3; do
  if [[ "${_attempt}" -gt 1 ]]; then
    echo "→ docker build retry ${_attempt}/3"
  fi
  : > "${_build_log}"
  set +e
  "${BUILD_CMD[@]}" "${BUILD_ARGS[@]}" 2>&1 | tee "${_build_log}"
  _rc=${PIPESTATUS[0]}
  set -e
  [[ "${_rc}" -eq 0 ]] && break
  if ! grep -qE "${_REGISTRY_TRANSIENT_RE}" "${_build_log}"; then
    _fail_tail
    exit "${_rc}"
  fi
  [[ "${_attempt}" -ge 3 ]] && break
  _sleep=$((15 * _attempt))
  _next=$((_attempt + 1))
  echo "→ registry transient error (HTTP 429/5xx); sleeping ${_sleep}s before retry ${_next}/3..." >&2
  sleep "${_sleep}"
  if [[ "${_attempt}" -eq 2 ]]; then
    _new_args=()
    _had_pull=0
    for _a in "${BUILD_ARGS[@]}"; do
      if [[ "${_a}" == "--pull" ]]; then _had_pull=1; continue; fi
      _new_args+=("${_a}")
    done
    if [[ "${_had_pull}" -eq 1 ]]; then
      echo "→ retry 3/3: dropping --pull (fall back to daemon cache for FROM image)" >&2
      BUILD_ARGS=("${_new_args[@]}")
    fi
  fi
done
if [[ "${_rc}" -ne 0 ]]; then
  _fail_tail
  echo "✗ docker build failed after 3 attempts (last rc=${_rc}); registry 429/5xx persisted" >&2
  exit "${_rc}"
fi

# FG-023: record stamp of the inputs that produced this image so a
# subsequent invocation with identical inputs can skip docker build.
mkdir -p "$(dirname "${STAMP_FILE}")"
bash "${ROOT}/scripts/stamp-image.sh" "${IMAGE_DIR}" > "${STAMP_FILE}"
