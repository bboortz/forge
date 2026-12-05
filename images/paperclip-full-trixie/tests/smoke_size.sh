#!/usr/bin/env bash
# Slim size smoke: ≤ 8 GB absolute ceiling. Paperclip with the optional extras
# opted in (FG-098 iteration-2) bundles ~10 agent-CLI prod runtimes
# (codex/claude-sdk/copilot/googleapis/mermaid/...) + the compiled native Rust
# Runner + the built PWA UI on top of base/node-slim-trixie. The Dockerfile
# already strips build cruft (Rust target/), wrong-platform binaries (musl/
# baseline/other-arch) and dev tooling; the remainder (~7 GB measured) is the
# inherent cost of the bundled extras. A future `paperclip-core-slim-trixie`
# sibling that drops the agent-CLI extras would be an order of magnitude
# smaller (see plan doc). Self-contained (no base-FROM parse) because the final
# FROM is ARG-indirect (${BASE_NODE_SLIM_REF}).
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-paperclip-full-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"
SIZE_CEILING="${SIZE_CEILING:-8000000000}"

docker image inspect "${IMAGE}" >/dev/null 2>&1 \
  || { echo "  ✗ ${IMAGE} not present — run make build first" >&2; exit 1; }

OUR_SIZE=$(docker image inspect --format='{{.Size}}' "${IMAGE}")
if [[ "${OUR_SIZE}" -gt "${SIZE_CEILING}" ]]; then
  echo "  ✗ size ${OUR_SIZE} exceeds absolute ceiling ${SIZE_CEILING}" >&2
  exit 1
fi
echo "  ✓ size ${OUR_SIZE}B ≤ ceiling ${SIZE_CEILING}B"
