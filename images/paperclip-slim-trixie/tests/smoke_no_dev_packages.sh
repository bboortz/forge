#!/usr/bin/env bash
# Smoke (FG-111): the build tools are gone from the disk and from the SBOM.
# pnpm keeps unlinked packages in node_modules/.pnpm for 7 days, where scanners
# still find them, so look at the files and not at pnpm's own state.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-paperclip-slim-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c '
  left="$(find /app -path "*/node_modules/.pnpm/*" -prune \( -name "storybook@*" \
    -o -name "turbo@*" -o -name "@playwright+test@*" \) -print)"
  [ -z "$left" ] || { echo "$left"; exit 1; }
' || { echo "  ✗ dev packages are still in the image" >&2; exit 1; }
if docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c 'cat /sbom.json' \
  | grep -oE '"purl": ?"pkg:npm/(storybook|turbo|(@|%40)playwright/test)@[^"]*"'; then
  echo "  ✗ dev packages are still in the SBOM" >&2; exit 1
fi
echo "  ✓ no dev packages on disk or in the SBOM"
