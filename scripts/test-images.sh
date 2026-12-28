#!/usr/bin/env bash
# Central smoke-test driver. Discovers every smoke_*.sh under
# images/<name>/tests/ and images/<tier>/<name>/tests/,
# resolves each script's IMAGE_NAME / IMAGE_TAG / REGISTRY from the image's
# image.yaml, and runs the script in that env.
#
# Usage:
#   scripts/test-images.sh                 # all images
#   scripts/test-images.sh base/python-scratch-trixie  # one image
#   scripts/test-images.sh --list          # print all smoke scripts, run nothing
#
# Exits non-zero if a script fails or if no script was found.
#
# Env overrides:
#   REGISTRY (default: forge-local)

set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
REGISTRY="${REGISTRY:-forge-local}"
SCOPE="${1:-}"
LIST=0
[[ "${SCOPE}" == "--list" ]] && { LIST=1; SCOPE=""; }

# shellcheck source=scripts/_image_yaml.sh disable=SC1091
. "${ROOT}/scripts/_image_yaml.sh"

if [[ -n "${SCOPE}" ]]; then
  image_dirs=("${ROOT}/images/${SCOPE}")
  [[ -f "${image_dirs[0]}/image.yaml" ]] || { echo "not an image dir (no image.yaml): ${image_dirs[0]}" >&2; exit 1; }
else
  # Same walk as discover-images.sh: image dirs sit at images/<name>/ or
  # images/<tier>/<name>/ (base/, builder/, pre-builder/, mirror/).
  mapfile -t image_dirs < <(find "${ROOT}/images" -mindepth 2 -maxdepth 3 -name image.yaml -printf '%h\n' | sort)
fi

shopt -s nullglob
total=0
fail=0

for dir in "${image_dirs[@]}"; do
  tests=("${dir}/tests/"smoke_*.sh)
  if [[ ${LIST} -eq 1 ]]; then
    for t in "${tests[@]}"; do echo "${t#"${ROOT}/"}"; done
    continue
  fi

  repo=$(image_yaml_repo "${dir}/image.yaml")
  tag=$(image_yaml_get   "${dir}/image.yaml" tag)
  name="${dir#"${ROOT}/images/"}"
  [[ ${#tests[@]} -eq 0 ]] && { echo "→ ${name}: no smoke scripts, skipping"; continue; }

  echo "→ ${name} (${repo}:${tag}): ${#tests[@]} script(s)"
  for t in "${tests[@]}"; do
    total=$((total+1))
    echo "  • $(basename "${t}")"
    if ! IMAGE_NAME="${repo}" IMAGE_TAG="${tag}" REGISTRY="${REGISTRY}" bash "${t}"; then
      fail=$((fail+1))
    fi
  done
done

[[ ${LIST} -eq 1 ]] && exit 0

echo
echo "test-images: ${total} script(s), ${fail} failure(s)"
# Zero scripts means discovery is broken, not that everything passed.
[[ ${total} -gt 0 && ${fail} -eq 0 ]]
