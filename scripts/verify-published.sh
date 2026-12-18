#!/usr/bin/env bash
# FG-094 — cosign-verify a single published forge image against the
# documented regex-identity.
#
# Usage: scripts/verify-published.sh <image_dir> <repo> <tag>
#   image_dir  dir under images/, e.g. "pre-builder/python-slim-trixie"
#   repo       GHCR path segment, e.g. "pre-builder/python-slim-trixie"
#   tag        primary tag published for that image, e.g. "3.14"
#
# Honours the discover-images.sh matrix shape (image_dir / repo / tag).
# Fails if the image's live signature can't be matched by the documented
# regex — i.e. forge is signing with an identity the documented verify
# command can't resolve. Called per-cell by the ci-nightly verify-published
# matrix (`ci.verify-published-nightly`).

set -euo pipefail

image_dir="${1:?usage: $0 <image_dir> <repo> <tag>}"
repo="${2:?usage: $0 <image_dir> <repo> <tag>}"
tag="${3:?usage: $0 <image_dir> <repo> <tag>}"

REGEX='^https://github\.com/bboortz/forge/\.github/workflows/build\.yml@refs/heads/.*$'
ISSUER='https://token.actions.githubusercontent.com'
REGISTRY="${FORGE_REGISTRY:-ghcr.io/bboortz}"
IMAGE="${REGISTRY}/${repo}:${tag}"

# A tag bumped on dev is published only after the dev → main release; until
# then the nightly (which runs on dev) would fail "manifest unknown" for it.
# Fall back to :latest ONLY when main's image.yaml still carries a different
# tag (bump pending release). If main has the same tag and it is missing,
# that is a real publish failure and stays red.
if ! docker manifest inspect "${IMAGE}" >/dev/null 2>&1; then
  git fetch -q --depth 1 origin main 2>/dev/null || true
  main_tag=$(git show "origin/main:images/${image_dir}/image.yaml" 2>/dev/null \
    | sed -nE 's/^tag:[[:space:]]*"?([^"[:space:]]+)"?.*/\1/p' | head -1)
  if [[ -n "${main_tag}" && "${main_tag}" != "${tag}" ]]; then
    printf '::warning::%s not published yet (dev tag %s, main tag %s, release pending) - verifying :latest\n' \
      "${REGISTRY}/${repo}" "${tag}" "${main_tag}"
    IMAGE="${REGISTRY}/${repo}:latest"
  fi
fi

printf '→ verify-published: %s\n' "${IMAGE}"

cosign verify \
  --certificate-identity-regexp "${REGEX}" \
  --certificate-oidc-issuer "${ISSUER}" \
  "${IMAGE}" >/dev/null || {
    printf '✗ cosign verify failed for %s (image_dir=%s)\n' "${IMAGE}" "${image_dir}" >&2
    printf '  Expected identity to match: %s\n' "${REGEX}" >&2
    exit 1
  }

printf '  ✓ %s signed by a forge build.yml OIDC identity\n' "${IMAGE}"
