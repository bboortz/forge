#!/usr/bin/env bash
# FG-024: emit a GHA matrix spec of all acceptance tests.
# Output on stdout: {"include":[{"test":"<path>","fg_id":"FG-NNN"},...]}
#
# Used by .github/workflows/ci-branch.yml to fan out one GHA job per test.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

# Discover all test_FG_<NNN>_*.sh under tests/acceptance/ in sorted order.
# Reject non-executable or oddly-named files (keeps the matrix list clean).
mapfile -t TESTS < <(find tests/acceptance -type f -name 'test_FG_*.sh' | sort)

if [[ ${#TESTS[@]} -eq 0 ]]; then
  echo "discover-tests.sh: no tests found under tests/acceptance/" >&2
  exit 1
fi

# Build the matrix include array one entry per test.
first=1
printf '{"include":['
for t in "${TESTS[@]}"; do
  base=$(basename "${t}")
  # FG-046 introduced split tests with letter-suffixes (test_FG_046a_… etc.)
  # so each sub-test gets its own matrix cell under the 6-min timeout cap.
  # fg_id for split tests is "FG-NNN<letter>" (e.g. FG-046a); otherwise FG-NNN.
  if [[ "${base}" =~ ^test_FG_([0-9]{3})([a-z]?)_ ]]; then
    fg_id="FG-${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
  else
    echo "discover-tests.sh: cannot parse FG id from ${t}" >&2
    exit 1
  fi
  if [[ "${first}" == "1" ]]; then
    first=0
  else
    printf ','
  fi
  # Per-cell timeout (minutes). Default 15 (FG-038 hang-guard); heavy
  # from-source cells that legitimately exceed it get an explicit bump.
  # FG-098b: cold Paperclip build (pnpm/Turbo monorepo + Rust Runner compile)
  # runs ~15-20 min + the postgres-backed serve.
  to=15
  [[ "${fg_id}" == "FG-098b" ]] && to=30
  [[ "${fg_id}" == "FG-099b" ]] && to=30
  [[ "${fg_id}" == "FG-111" ]] && to=30
  [[ "${fg_id}" == "FG-099c" ]] && to=30
  # FG-100: builds paperclip-full-trixie (same ~14-min cold build as FG-099c)
  # + the postgres-free git smokes + the foreign-ownership functional check.
  [[ "${fg_id}" == "FG-100" ]] && to=30
  # FG-101: builds paperclip-full-trixie (same ~14-min cold build) + the
  # curl/gh/rsync/jq smokes + the full-toolset PATH check. Cancelled at 15m29s
  # on dev CI (run 47668147022) under the default 15-min cap; needs the sibling
  # 30-min bump.
  [[ "${fg_id}" == "FG-101" ]] && to=30
  # FG-102: builds paperclip-full-trixie (same ~14-min cold build) + pulls the
  # builder/zig-trixie toolchain; needs the heavy-build cell timeout.
  [[ "${fg_id}" == "FG-102" ]] && to=30
  printf '{"test":"%s","fg_id":"%s","timeout":%s}' "${t}" "${fg_id}" "${to}"
done
printf ']}'
echo
