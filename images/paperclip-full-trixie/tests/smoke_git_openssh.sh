#!/usr/bin/env bash
# Smoke — git + openssh-client present + runnable, and git's system-wide
# safe.directory='*' is baked (FG-100). The bundled agent CLIs shell out to
# git for clone/status/diff/commit/push against the bind-mounted host repos;
# openssh-client gives SSH-remote + known_hosts support. safe.directory='*'
# bypasses git's "dubious ownership" refusal when a host repo is owned by a
# different UID than the container's runtime user (65532).
#
# The `ssh -V` check doubles as proof that the nonroot uid 65532 resolves to a
# passwd entry: OpenSSH getpwuid()s at startup and fatals ("No user exists for
# uid 65532") otherwise — the base/node-slim-trixie chain ships no such entry,
# so FG-100 adds one in the Dockerfile.
#
# Deterministic config-presence + binary-presence checks (no bind mount): the
# full foreign-ownership functional proof lives in the FG-100 acceptance test,
# which can create a host-owned repo and mount it in.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-paperclip-full-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

run() {
  local desc="$1"; shift
  set +e
  out="$(docker run --rm --entrypoint "$1" "${IMAGE}" "${@:2}" 2>&1)"
  rc=$?
  set -e
  if [[ $rc -ne 0 ]]; then
    echo "  ✗ ${desc} exited ${rc}: ${out}" >&2
    exit 1
  fi
  printf '%s' "${out}"
}

# git present + a 2.x version.
gitver="$(run 'git --version' git --version)"
case "${gitver}" in
  "git version 2."*) ;;
  *) echo "  ✗ expected 'git version 2.*', got: ${gitver}" >&2; exit 1 ;;
esac
echo "  ✓ ${gitver}"

# ssh (openssh-client) present. `ssh -V` prints to stderr and exits 0.
sshver="$(run 'ssh -V' ssh -V)"
case "${sshver}" in
  *OpenSSH*) ;;
  *) echo "  ✗ expected OpenSSH in 'ssh -V', got: ${sshver}" >&2; exit 1 ;;
esac
echo "  ✓ ${sshver}"

# system-wide safe.directory='*' baked.
safe="$(run 'git config --system --get-all safe.directory' git config --system --get-all safe.directory)"
case "${safe}" in
  *'*'*) ;;
  *) echo "  ✗ expected safe.directory to contain '*', got: ${safe}" >&2; exit 1 ;;
esac
echo "  ✓ safe.directory '*' (system-wide; bypasses dubious-ownership on bind-mounted host repos)"
