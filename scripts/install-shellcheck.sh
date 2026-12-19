#!/usr/bin/env bash
# install-shellcheck.sh — install the pinned ShellCheck release for CI.
#
# Primary source: the upstream GitHub release tarball, verified against a
# pinned SHA256. Fallback: the koalaman/shellcheck Docker Hub image via
# install-tool-from-docker.sh. Docker Hub alone wasn't enough: every CI job
# installs ShellCheck, and anonymous pulls from shared GHA runner IPs hit
# `429 Too Many Requests` (ci-branch 50494809179, FG-038 job, 2026-12-19).
#
# The tarball's binary is byte-identical to the image's /bin/shellcheck
# (sha256 2e1c33d3…aece46, checked 2026-12-19). ShellCheck v0.12.0 is pinned
# to match dev hosts (SC2337; see #281). Bump SHELLCHECK_VERSION and
# SHELLCHECK_SHA256 together; `make check-versions` tracks upstream.
#
# Usage: scripts/install-shellcheck.sh <dest>   e.g. /usr/local/bin/shellcheck

set -euo pipefail

SHELLCHECK_VERSION="v0.12.0"
SHELLCHECK_SHA256="28827970d4166f58329182a0593f506ea54b40e34f18414ff43392baff9dc754"

DEST="${1:?usage: $0 <dest>}"
URL="https://github.com/koalaman/shellcheck/releases/download/${SHELLCHECK_VERSION}/shellcheck-${SHELLCHECK_VERSION}.linux.x86_64.tar.xz"

tmp=$(mktemp -d)
trap 'rm -rf "${tmp}"' EXIT

if curl -fsSL --retry 5 --retry-all-errors --retry-delay 5 --max-time 120 -o "${tmp}/sc.tar.xz" "${URL}" \
   && echo "${SHELLCHECK_SHA256}  ${tmp}/sc.tar.xz" | sha256sum -c --quiet -; then
  tar -xJf "${tmp}/sc.tar.xz" -C "${tmp}"
  install -m 0755 "${tmp}/shellcheck-${SHELLCHECK_VERSION}/shellcheck" "${DEST}"
  echo "install-shellcheck: ${SHELLCHECK_VERSION} from GitHub release (sha256 verified) → ${DEST}"
else
  echo "install-shellcheck: GitHub release download/verify failed; falling back to Docker Hub" >&2
  bash "$(dirname "$0")/install-tool-from-docker.sh" "koalaman/shellcheck:${SHELLCHECK_VERSION}" /bin/shellcheck "${DEST}"
fi

"${DEST}" --version | grep -x "version: ${SHELLCHECK_VERSION#v}" >/dev/null \
  || { echo "install-shellcheck: ${DEST} is not ShellCheck ${SHELLCHECK_VERSION}" >&2; exit 1; }
