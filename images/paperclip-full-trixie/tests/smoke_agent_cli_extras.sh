#!/usr/bin/env bash
# Smoke — the bundled agent-CLI extras ARE present (full variant's defining
# difference from paperclip-slim-trixie). At least one of codex/claude-agent-
# sdk/copilot/opencode exists in the pnpm store.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-paperclip-full-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

hits=$(docker run --rm --entrypoint=/bin/sh "${IMAGE}" -c \
  'ls -d /app/node_modules/.pnpm/@openai+codex* /app/node_modules/.pnpm/@anthropic-ai+claude-agent-sdk* /app/node_modules/.pnpm/@github+copilot* /app/node_modules/.pnpm/opencode* 2>/dev/null | head' 2>/dev/null || true)
if [[ -z "${hits}" ]]; then
  echo "  ✗ no agent-CLI extras found — this should be the FULL variant" >&2
  exit 1
fi
echo "  ✓ agent-CLI extras present:"
# shellcheck disable=SC2001
echo "${hits}" | sed 's#/app/node_modules/.pnpm/#      #'
