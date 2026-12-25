#!/usr/bin/env bash
# Smoke: SIGHUP loads a renewed TLS cert without dropping clients (homelab irc-cert-renew).
set -euo pipefail

# shellcheck source=images/ergo-scratch-trixie/tests/ergo-server.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/ergo-server.sh"

start_ergo
make_cert
python3 "${IRC_CLIENT}" rehash 127.0.0.1 "$(host_port 6697)" "${PASSWORD}" "${CID}"
echo "  ✓ TLS on 6697; SIGHUP swapped the certificate, client stayed connected"
