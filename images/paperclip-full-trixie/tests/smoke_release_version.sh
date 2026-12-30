#!/usr/bin/env bash
# Smoke (FG-111): the image says which Paperclip release it is. Upstream's source
# has the placeholder 0.3.1, and scanners report old, fixed advisories for that.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-paperclip-full-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

versions="$(docker run --rm --entrypoint=/usr/local/bin/node "${IMAGE}" -p '
  const fs = require("fs");
  const pkg = (p) => JSON.parse(fs.readFileSync(`/app/${p}/package.json`)).version;
  const stamp = "/app/.paperclip-build-version";
  [pkg("server"), pkg("cli"), fs.existsSync(stamp) ? fs.readFileSync(stamp, "utf8").trim() : "-"]
    .join("\n")')"
if [[ "$(sort -u <<<"${versions}" | wc -l)" -ne 1 ]] \
  || ! grep -qE '^20[0-9]{2}\.[0-9]+\.[0-9]+' <<<"${versions}"; then
  echo "  ✗ server, cli and build stamp must all name the release, got:" >&2
  echo "${versions}" >&2
  exit 1
fi
echo "  ✓ Paperclip release $(head -1 <<<"${versions}")"
