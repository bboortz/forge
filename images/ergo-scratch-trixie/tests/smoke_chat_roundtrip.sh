#!/usr/bin/env bash
# Smoke: the server password is enforced and a channel message is delivered.
set -euo pipefail

# shellcheck source=images/ergo-scratch-trixie/tests/ergo-server.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/ergo-server.sh"

start_ergo
python3 "${IRC_CLIENT}" chat 127.0.0.1 "$(host_port 6667)" "${PASSWORD}"
echo "  ✓ PRIVMSG delivered between two clients"
python3 "${IRC_CLIENT}" reject 127.0.0.1 "$(host_port 6667)" wrong-password
echo "  ✓ wrong server password refused"
