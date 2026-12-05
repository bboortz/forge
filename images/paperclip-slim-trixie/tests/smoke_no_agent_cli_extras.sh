#!/usr/bin/env bash
# Smoke — the large bundled agent-CLI binary packages are ABSENT (core
# variant). paperclip-slim is HTTP-adapter-driven; the local-CLI adapters
# live in paperclip-full-trixie. Counterpart to full's smoke_agent_cli_extras.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-paperclip-slim-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

hits=$(docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c \
  'ls -d /app/node_modules/.pnpm/@openai+codex* /app/node_modules/.pnpm/@anthropic-ai+claude-agent-sdk* /app/node_modules/.pnpm/@github+copilot* /app/node_modules/.pnpm/opencode@* /app/node_modules/.pnpm/opencode-* 2>/dev/null | head' 2>/dev/null || true)
if [[ -n "${hits}" ]]; then
  echo "  ✗ agent-CLI extras still present in the CORE variant:" >&2
  # shellcheck disable=SC2001
  echo "${hits}" | sed 's/^/      /' >&2
  exit 1
fi
echo "  ✓ no bundled agent-CLI extras (core variant)"
