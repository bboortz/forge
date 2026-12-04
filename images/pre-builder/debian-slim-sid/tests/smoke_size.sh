#!/usr/bin/env bash
# Smoke — final image size ≤ upstream base × 2.0.
#
# Why a ratio (not an absolute ceiling like the trixie sibling) and why 2.0:
# sid is rolling-release, so `apt-get upgrade` re-layers nearly every package
# from the base. Docker layers are additive — upgraded bytes stack on top of
# the base layer rather than replacing it — so the apt-upgrade delta scales
# with the base size, approaching a 2× image in the limit where every package
# has been upgraded once. Empirically the steady-state ratio is ~1.46 and is
# stable across environments, whereas the absolute `.Size` differs ~2.6×
# between CI (containerd store) and a local overlay2 daemon — which is exactly
# why an absolute ceiling is not portable here and the ratio is. The 2.0 cap
# tolerates full rolling-upgrade churn while still flagging genuine bloat
# (a mistaken heavy install, dropped --no-install-recommends, or a missing
# apt-lists cleanup would push the image beyond 2× the base).
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-pre-builder/debian-slim-sid}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"
BUDGET_RATIO_NUM="${BUDGET_RATIO_NUM:-20}"
BUDGET_RATIO_DEN="${BUDGET_RATIO_DEN:-10}"

DOCKERFILE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/Dockerfile"
BASE=$(awk 'toupper($1) == "FROM" && $2 !~ /^scratch$/ { print $2 }' "${DOCKERFILE}" | tail -1 | awk '{print $1}')
if [[ -z "${BASE}" ]]; then
  echo "  ✗ could not parse FROM reference from ${DOCKERFILE}" >&2
  exit 1
fi

docker image inspect "${BASE}"  >/dev/null 2>&1 || docker pull  "${BASE}"  >/dev/null
docker image inspect "${IMAGE}" >/dev/null 2>&1 || { echo "  ✗ ${IMAGE} not present — run make build first" >&2; exit 1; }

BASE_SIZE=$(docker image inspect --format='{{.Size}}' "${BASE}")
OUR_SIZE=$(docker image inspect --format='{{.Size}}' "${IMAGE}")
BUDGET=$(( BASE_SIZE * BUDGET_RATIO_NUM / BUDGET_RATIO_DEN ))

if [[ "${OUR_SIZE}" -gt "${BUDGET}" ]]; then
  echo "  ✗ size ${OUR_SIZE} exceeds budget ${BUDGET} (base ${BASE_SIZE} × ${BUDGET_RATIO_NUM}/${BUDGET_RATIO_DEN})" >&2
  exit 1
fi
echo "  ✓ size ${OUR_SIZE}B ≤ budget ${BUDGET}B (base ${BASE} = ${BASE_SIZE}B × ${BUDGET_RATIO_NUM}/${BUDGET_RATIO_DEN})"
