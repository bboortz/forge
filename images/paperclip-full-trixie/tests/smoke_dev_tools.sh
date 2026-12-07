#!/usr/bin/env bash
# Smoke — the FG-102 build/scan dev tools (make, gitleaks, zig) are present and
# runnable in the runtime. Together with FG-100's git + ssh and FG-101's
# curl/gh/rsync/jq this gives the bundled agent CLIs the build/scan half of the
# toolchain: make orchestrates builds, zig compiles / cross-compiles (incl.
# `zig cc`), gitleaks scans a checkout for leaked secrets before a push.
#
# make is a Debian-archive package in the runtime apt block; gitleaks is
# downloaded + SHA256-verified in the builder stage and COPY'd in (no
# third-party apt repo); zig is COPY'd from the forge builder/zig-trixie image.
# Version/self-test invocations only (no network, no repo).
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

# make present (GNU Make).
makever="$(run 'make --version' make --version)"
case "${makever}" in
  *"GNU Make"*) ;;
  *) echo "  ✗ expected 'GNU Make ...', got: ${makever}" >&2; exit 1 ;;
esac
echo "  ✓ $(printf '%s' "${makever}" | head -1)"

# gitleaks present + an 8.x version. `gitleaks version` prints a bare version
# string (e.g. '8.30.1'); older builds may prefix 'v'.
glver="$(run 'gitleaks version' gitleaks version)"
case "${glver}" in
  8.*|v8.*) ;;
  *) echo "  ✗ expected gitleaks '8.*', got: ${glver}" >&2; exit 1 ;;
esac
echo "  ✓ gitleaks $(printf '%s' "${glver}" | head -1)"

# zig present + reports a MAJOR.MINOR version (e.g. '0.17.1').
zigver="$(run 'zig version' zig version)"
case "${zigver}" in
  [0-9]*.[0-9]*) ;;
  *) echo "  ✗ expected zig 'MAJOR.MINOR...', got: ${zigver}" >&2; exit 1 ;;
esac
echo "  ✓ zig $(printf '%s' "${zigver}" | head -1)"
