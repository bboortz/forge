#!/usr/bin/env bash
# Sourced by the smokes that need a running Ergo. Starts it the way homelab
# does: explicit entrypoint, bind-mounted /ircd, and a uid that is not the
# image's own (here the caller's, so the temp dir stays removable).
#
# Sets IMAGE, DATA (host dir mounted at /ircd), CID, PASSWORD and the
# IRC_CLIENT path; provides start_ergo, stop_ergo, host_port and make_cert.

IMAGE="${REGISTRY:-forge-local}/${IMAGE_NAME:-ergo-scratch-trixie}:${IMAGE_TAG:-2.19}"
# shellcheck disable=SC2034  # used by the sourcing smokes
IRC_CLIENT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/irc_client.py"
PASSWORD="forge-smoke"
CID="fg110-ergo-$$-${RANDOM}"
DATA="$(mktemp -d)"
trap 'stop_ergo; rm -rf "${DATA}"' EXIT

ergo_cli() { docker run --rm -i --user "$(id -u):$(id -g)" -v "${DATA}:/ircd" "${IMAGE}" "$@"; }

make_cert() { rm -f "${DATA}"/{fullchain,privkey}.pem; ergo_cli mkcerts --conf /ircd/ircd.yaml --quiet; }

host_port() { docker port "${CID}" "$1/tcp" | head -1 | sed 's/.*://'; }

stop_ergo() { docker rm -f "${CID}" >/dev/null 2>&1 || true; }

start_ergo() {
  docker run -d --name "${CID}" --user "$(id -u):$(id -g)" \
    --entrypoint /ircd-bin/ergo -v "${DATA}:/ircd" \
    -p 127.0.0.1::6667 -p 127.0.0.1::6697 \
    "${IMAGE}" run --conf /ircd/ircd.yaml >/dev/null
  for _ in $(seq 1 30); do
    docker exec "${CID}" /hc -t 1 tcp://127.0.0.1:6667 >/dev/null 2>&1 && return 0
    sleep 0.5
  done
  echo "  ✗ Ergo never listened on 6667:" >&2
  docker logs "${CID}" >&2
  return 1
}

# The image's own config template, opened up for published ports and closed
# with a server password (hashed by the image's genpasswd, as homelab does).
hash="$(echo "${PASSWORD}" | ergo_cli genpasswd)"
[[ "${hash}" == \$2* ]] || { echo "  ✗ genpasswd did not print a bcrypt hash: ${hash}" >&2; exit 1; }
docker run --rm "${IMAGE}" defaultconfig | HASH="${hash}" python3 -c '
import os, re, sys
c = sys.stdin.read()
c, n1 = re.subn(r"(?m)^(\s*)\"127\.0\.0\.1:6667\":.*$", r"""\1":6667":""", c)
c, n2 = re.subn(r"(?m)^\s*\"\[::1\]:6667\":.*\n", "", c)
c, n3 = re.subn(r"(?m)^    casemapping:", "    password: \"" + os.environ["HASH"] + "\"\n    casemapping:", c)
c, n4 = re.subn(r"(?m)^    path: languages$", "    path: /ircd-bin/languages", c)
c, n5 = re.subn(r"(?m)^(\s*)login-via-pass-command: true", r"\1login-via-pass-command: false", c)
assert (n1, n2, n3, n4, n5) == (1, 1, 1, 1, 1), f"default.yaml changed shape: {(n1, n2, n3, n4, n5)}"
print(c)
' > "${DATA}/ircd.yaml"
: > "${DATA}/ergo.motd"
make_cert
