#!/usr/bin/env bash
# FG-104 — run the FG-019 scan-regression gate against EVERY published image.
#
# The nightly only exercises scan-regression inside a handful of acceptance
# tests (FG-019, FG-032, ...), against freshly built forge-local images. On
# 2026-12-18 that left 29/50 PUBLISHED digests red on the gate without any
# signal. This walks scripts/discover-images.sh and points scan-regression
# at ghcr.io (REGISTRY override), so a new upstream CVE on any shipped image
# surfaces within a week (weekly version-audit workflow) or on demand.
#
# Usage:
#   scripts/scan-published.sh             scan all published images
#   scripts/scan-published.sh --dry-run   list the refs that would be scanned
#
# Env:
#   SCAN_PUBLISHED_REGISTRY  default ghcr.io/bboortz
#   SCAN_PUBLISHED_JOBS      parallel scans, default 4
#   SCAN_PUBLISHED_FILTER    optional ERE on image_dir to scope the run
#   SCAN_PUBLISHED_PRUNE     1 → docker rmi each image after its scan (CI runner
#                            disk; 50 images do not fit at once — FG-103 lesson)
#   SCAN_REGRESSION_GRYPE_TIMEOUT  per-image grype timeout, default 600 here
#
# Robustness (first CI run, 2026-12-18 — 8 images "failed" with no finding):
#   - the grype DB is fetched ONCE before the parallel scans; N cold grype
#     processes racing the same download blew scan-regression's timeout.
#   - an image whose dev tag is not published yet (dev ahead of main, e.g. a
#     version bump awaiting release) is scanned at :latest, with a NOTE.
#   - a failure without CVE lines shows the error tail, never an empty section.
#
# Output: one line per image + a markdown summary of failures (new CRITICALs
# not covered by scan-baseline.json or PROMISES waivers).
# Exit: 0 all green; 1 any image failed the gate; 2 environment problem.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

REGISTRY_URL="${SCAN_PUBLISHED_REGISTRY:-ghcr.io/bboortz}"
JOBS="${SCAN_PUBLISHED_JOBS:-4}"
FILTER="${SCAN_PUBLISHED_FILTER:-.}"
DRY=0
[[ "${1:-}" == "--dry-run" ]] && DRY=1

mapfile -t rows < <(bash scripts/discover-images.sh \
  | jq -r '.include[] | "\(.image_dir) \(.repo):\(.tag)"' \
  | grep -E "^(${FILTER})" || true)
[[ "${#rows[@]}" -gt 0 ]] || { echo "scan-published: no images matched '${FILTER}'" >&2; exit 2; }

if [[ "${DRY}" -eq 1 ]]; then
  for r in "${rows[@]}"; do echo "${REGISTRY_URL}/${r#* }"; done
  exit 0
fi

command -v grype >/dev/null || { echo "scan-published: grype not on PATH" >&2; exit 2; }
grype db update >/dev/null 2>&1 || grype db check >/dev/null 2>&1 \
  || { echo "scan-published: grype vulnerability DB unavailable" >&2; exit 2; }
export GRYPE_DB_AUTO_UPDATE=false
export SCAN_REGRESSION_GRYPE_TIMEOUT="${SCAN_REGRESSION_GRYPE_TIMEOUT:-600}"

out=$(mktemp -d); trap 'rm -rf "${out}"' EXIT
export REGISTRY="${REGISTRY_URL}" out
export SCAN_PUBLISHED_PRUNE="${SCAN_PUBLISHED_PRUNE:-0}"

scan_one() {
  local dir="$1" ref="$2" log
  log="${out}/$(echo "${dir}" | tr '/' '_').log"
  unset SCAN_REGRESSION_TAG
  if ! docker manifest inspect "${REGISTRY}/${ref}" >/dev/null 2>&1; then
    if docker manifest inspect "${REGISTRY}/${ref%:*}:latest" >/dev/null 2>&1; then
      export SCAN_REGRESSION_TAG=latest
      echo "${dir}: :${ref##*:} not published yet (dev ahead of main) — scanned :latest" \
        > "${out}/$(echo "${dir}" | tr '/' '_').note"
    else
      echo "SKIP ${dir}"
      echo "${dir}: neither :${ref##*:} nor :latest is published" \
        > "${out}/$(echo "${dir}" | tr '/' '_').note"
      return 0
    fi
  fi
  if python3 scripts/scan-regression.py "${dir}" > "${log}" 2>&1; then
    echo "ok   ${dir}"
  else
    echo "FAIL ${dir}"
  fi
  if [[ "${SCAN_PUBLISHED_PRUNE}" == "1" ]]; then
    local ref
    ref=$(sed -nE 's/^→ scan-regression .* \((.*)\)$/\1/p' "${log}" | head -1)
    if [[ -n "${ref}" ]]; then
      docker image rm -f "${ref}" >/dev/null 2>&1 || true
    fi
  fi
}
export -f scan_one

# shellcheck disable=SC2016  # $1 expands inside the child bash, by design
printf '%s\n' "${rows[@]}" | xargs -P "${JOBS}" -L1 bash -c 'scan_one "$1" "$2"' _ \
  | sort -k2 | tee "${out}/status.txt"

fails=$(grep -c '^FAIL' "${out}/status.txt" || true)
if compgen -G "${out}/*.note" >/dev/null; then
  echo
  echo "## scan-published notes"
  echo
  cat "${out}"/*.note | sort | sed 's/^/- /'
fi
echo
echo "## scan-published: ${fails} of ${#rows[@]} published image(s) fail the scan-regression gate"
if [[ "${fails}" -gt 0 ]]; then
  echo
  while read -r _ dir; do
    echo "### ${dir}"
    log="${out}/$(echo "${dir}" | tr '/' '_').log"
    if grep -qE '^\s+- (CVE|GHSA|GO)-' "${log}"; then
      grep -E '^\s+- (CVE|GHSA|GO)-' "${log}" | sed 's/^ */- /; s/^- - /- /'
    else
      echo "- error (no CVE list): $(grep -v '^\s*$' "${log}" | tail -3 | tr '\n' ' ' | cut -c1-300)"
    fi
    echo
  done < <(grep '^FAIL' "${out}/status.txt")
  echo "Triage per docs/specs/version-audit.md: fix (bump / rebuild) when a fixed version exists;"
  echo "otherwise waiver (absence.os-cves) or scan-baseline acceptance with the upstream status cited."
  exit 1
fi
