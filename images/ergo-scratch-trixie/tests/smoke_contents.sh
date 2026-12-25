#!/usr/bin/env bash
# Smoke: upstream paths, SBOM and CA bundle present; no active config baked in.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-ergo-scratch-trixie}"
IMAGE_TAG="${IMAGE_TAG:-2.19}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

TMP="$(mktemp -d)"
CID="$(docker create "${IMAGE}")"
trap 'docker rm -v "${CID}" >/dev/null 2>&1 || true; rm -rf "${TMP}"' EXIT
docker export "${CID}" -o "${TMP}/fs.tar"
tar -tvf "${TMP}/fs.tar" --numeric-owner > "${TMP}/list"

for path in ircd-bin/ergo ircd-bin/default.yaml ircd-bin/languages/de-DE-irc.lang.json \
            ircd/ergo.motd hc sbom.json etc/ssl/certs/ca-certificates.crt; do
  grep -qE " ${path}\$" "${TMP}/list" || { echo "  ✗ missing: /${path}" >&2; exit 1; }
done
echo "  ✓ upstream /ircd-bin layout, motd, /hc, SBOM and CA bundle present"

if grep -qE ' ircd/ircd\.yaml$' "${TMP}/list"; then
  echo "  ✗ /ircd/ircd.yaml is baked in; operators must supply the active config" >&2; exit 1
fi
echo "  ✓ no active config baked in"

grep -qE ' 65532/65532 .* ircd/$' "${TMP}/list" || { echo "  ✗ /ircd not owned by 65532" >&2; exit 1; }
echo "  ✓ /ircd writable by the image user"

tar -xf "${TMP}/fs.tar" -C "${TMP}" ircd-bin/default.yaml
grep -q 'path: /ircd-bin/languages' "${TMP}/ircd-bin/default.yaml" \
  || { echo "  ✗ default.yaml still has the relative languages path" >&2; exit 1; }
tar -xOf "${TMP}/fs.tar" sbom.json \
  | jq -e '.bomFormat == "CycloneDX" and any(.components[]; .name == "stdlib") and any(.components[]; .name == "golang.org/x/crypto")' >/dev/null \
  || { echo "  ✗ SBOM lacks the binary's Go modules + stdlib" >&2; exit 1; }
echo "  ✓ SBOM lists the binary's Go modules and stdlib"

env_vars="$(docker inspect --format '{{json .Config.Env}}' "${IMAGE}")"
[[ "${env_vars}" == *'SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt'* ]] \
  || { echo "  ✗ SSL_CERT_FILE not re-declared (FG-009): ${env_vars}" >&2; exit 1; }
echo "  ✓ SSL_CERT_FILE re-declared"
