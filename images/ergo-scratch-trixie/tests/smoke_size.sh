#!/usr/bin/env bash
# Scratch size smoke: ≤ 60 MB absolute ceiling.
set -euo pipefail

SIZE_CEILING=${SIZE_CEILING:-60000000}
export SIZE_CEILING
export IMAGE_NAME="${IMAGE_NAME:-ergo-scratch-trixie}"
export IMAGE_TAG="${IMAGE_TAG:-2.19}"
export REGISTRY="${REGISTRY:-forge-local}"

exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../pre-builder/python-slim-trixie/tests" && pwd)/smoke_size.sh"
