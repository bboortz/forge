#!/usr/bin/env bash
# Smoke — python3 is present + runnable at runtime (RK-PYRUNTIME). Paperclip's
# optional Python-CLI integrations (local Claude/Codex adapters) shell out to
# python3; base/node-slim-trixie is Node-only, so FG-098 adds the interpreter
# in the runtime apt block. Without this, those integrations fail with
# "python3: not found".
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-paperclip-full-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

set +e
out=$(docker run --rm --entrypoint=/usr/bin/python3 "${IMAGE}" --version 2>&1)
rc=$?
set -e
if [[ $rc -ne 0 ]]; then
  echo "  ✗ python3 --version exited ${rc}: ${out}" >&2
  exit 1
fi
case "${out}" in
  Python\ 3.*) ;;
  *) echo "  ✗ expected 'Python 3.*', got: ${out}" >&2; exit 1 ;;
esac
echo "  ✓ ${out} (Python-CLI integration surface)"
