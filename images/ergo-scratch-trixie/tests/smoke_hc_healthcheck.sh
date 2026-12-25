#!/usr/bin/env bash
# Smoke: the baked HEALTHCHECK turns healthy, and /hc reports a closed port.
set -euo pipefail

# shellcheck source=images/ergo-scratch-trixie/tests/ergo-server.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/ergo-server.sh"

start_ergo
status=""
for _ in $(seq 1 45); do
  status="$(docker inspect --format '{{.State.Health.Status}}' "${CID}")"
  [[ "${status}" == healthy ]] && break
  sleep 1
done
[[ "${status}" == healthy ]] || { echo "  ✗ health status: ${status}" >&2; exit 1; }
echo "  ✓ baked HEALTHCHECK reports healthy"
if docker exec "${CID}" /hc -t 2 tcp://127.0.0.1:9999 >/dev/null 2>&1; then
  echo "  ✗ /hc succeeded against a closed port" >&2; exit 1
fi
echo "  ✓ /hc fails on a closed port"
