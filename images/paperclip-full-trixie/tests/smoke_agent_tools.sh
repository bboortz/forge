#!/usr/bin/env bash
# Smoke — the FG-101 agent CLI tools (curl, gh, rsync, jq) are present and
# runnable in the runtime. Together with FG-100's git + ssh (smoke_git_openssh.sh)
# this completes the git/curl/gh/ssh/rsync/jq toolset the bundled agent CLIs
# rely on: gh drives GitHub (PRs/issues/Actions/`gh api`), curl makes HTTP
# calls, rsync syncs trees, jq parses JSON.
#
# curl/rsync/jq are Debian-archive packages installed in the runtime apt block;
# gh is downloaded + SHA256-verified in the builder stage and COPY'd in (no
# third-party apt repo). gh auth is supplied at deploy via GH_TOKEN/GITHUB_TOKEN
# — not exercised here (version/self-test invocations only, no network).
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

# curl present.
curlver="$(run 'curl --version' curl --version)"
case "${curlver}" in
  curl\ *) ;;
  *) echo "  ✗ expected 'curl ...', got: ${curlver}" >&2; exit 1 ;;
esac
echo "  ✓ $(printf '%s' "${curlver}" | head -1)"

# gh present + a 2.x version.
ghver="$(run 'gh --version' gh --version)"
case "${ghver}" in
  *"gh version 2."*) ;;
  *) echo "  ✗ expected 'gh version 2.*', got: ${ghver}" >&2; exit 1 ;;
esac
echo "  ✓ $(printf '%s' "${ghver}" | head -1)"

# rsync present.
rsyncver="$(run 'rsync --version' rsync --version)"
case "${rsyncver}" in
  *"rsync  version"*|*"rsync version"*) ;;
  *) echo "  ✗ expected rsync version banner, got: ${rsyncver}" >&2; exit 1 ;;
esac
echo "  ✓ $(printf '%s' "${rsyncver}" | head -1)"

# jq present + actually parses JSON.
jqout="$(run 'jq parse' jq -n '{a:1}|.a')"
case "${jqout}" in
  1) ;;
  *) echo "  ✗ expected jq to emit '1', got: ${jqout}" >&2; exit 1 ;;
esac
echo "  ✓ jq parses JSON (jq -n '{a:1}|.a' → 1)"
