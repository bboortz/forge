#!/usr/bin/env bash
# Smoke: an account registered with NickServ survives a container replacement.
set -euo pipefail

# shellcheck source=images/ergo-scratch-trixie/tests/ergo-server.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/ergo-server.sh"

start_ergo
python3 "${IRC_CLIENT}" register 127.0.0.1 "$(host_port 6667)" "${PASSWORD}" dave dave-secret-1
docker stop -t 10 "${CID}" >/dev/null
rc="$(docker inspect --format '{{.State.ExitCode}}' "${CID}")"
[[ "${rc}" == 0 ]] || { echo "  ✗ SIGTERM exit code ${rc}, expected 0" >&2; exit 1; }
echo "  ✓ clean SIGTERM shutdown"
stop_ergo
start_ergo
python3 "${IRC_CLIENT}" sasl 127.0.0.1 "$(host_port 6667)" "${PASSWORD}" dave dave-secret-1
echo "  ✓ account persisted in /ircd; SASL login works in a new container"
