#!/usr/bin/env bash
# ci-apt-install.sh — `apt-get update` + `apt-get install` for GHA runners,
# hardened against third-party apt repos the runner image ships.
#
# GitHub's ubuntu runner image preconfigures packages.microsoft.com. On
# 2026-12-21 it answered `403 Forbidden` for the 26.04 "resolute" InRelease,
# so `apt-get update` exited 100 and failed the whole job before any Forge
# code ran (ci-branch 50738963075 FG-046b; PR #295 FG-010 + FG-048b). Forge CI
# only installs Ubuntu-archive packages (jq, python3-yaml), so drop the
# Microsoft source and retry the update to ride out archive mirror flaps.
#
# Usage: sudo scripts/ci-apt-install.sh <pkg>...

set -euo pipefail

if [[ $# -eq 0 ]]; then
  echo "usage: $0 <pkg>..." >&2
  exit 2
fi

shopt -s nullglob
for f in /etc/apt/sources.list.d/microsoft*; do
  echo "ci-apt-install: removing third-party apt source ${f}"
  rm -f "${f}"
done

for attempt in 1 2 3; do
  if apt-get update -qq; then
    break
  fi
  if [[ ${attempt} -eq 3 ]]; then
    echo "ci-apt-install: apt-get update failed after ${attempt} attempts" >&2
    exit 1
  fi
  echo "ci-apt-install: apt-get update failed (attempt ${attempt}), retrying in $((attempt * 15))s" >&2
  sleep $((attempt * 15))
done

DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "$@"
