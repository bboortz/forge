#!/usr/bin/env bash
#
# Covers: FG-104
# CAPs:   ci.version-audit-pins, ci.scan-published-fleet, ci.weekly-version-audit
#
# Validates FG-104: the recurring (weekly) "are we up to date and secure?"
# audit. Three moving parts:
#
#   1. scripts/check-upstream-versions.py (`make check-versions`) — one
#      declarative registry of every hand-maintained version pin in the repo,
#      compared against upstream's latest release in the same track plus OSV
#      advisories on the pinned version. Exits 1 on `behind` / `vulnerable`;
#      a newer *line* (new major / new LTS) is reported as `major-available`
#      without failing — that is a story, not a routine bump.
#   2. scripts/scan-published.sh (`make scan-published`) — the FG-019
#      scan-regression gate run against EVERY published GHCR digest (the
#      nightly only exercises the gate inside a few acceptance tests; on
#      2026-12-18 29/50 published images were red without anyone seeing).
#   3. .github/workflows/version-audit.yml — weekly cron running both and
#      opening / updating a `version-audit` issue when either fails.
#
# Sections 1-6 are offline (fixture mode). No network, no docker.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-104]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

CHK=scripts/check-upstream-versions.py
TMP=$(mktemp -d); trap 'rm -rf "${TMP}"' EXIT

# --- (1) registry lists every expected pin with a non-empty current value ---
say "1. check-upstream-versions --list covers every hand-maintained pin"
[[ -f "${CHK}" ]] || fail "${CHK} missing"
python3 "${CHK}" --list > "${TMP}/list.txt" || fail "--list exited non-zero"
for pin in cosign hadolint terraform node_exporter gosu zig hermes-agent \
           golang node python postgres php nextcloud ubuntu \
           pip:ansible-lint pip:fastapi pip:PyJWT pip:pytest pip:pytest-xdist pip:ruff pip:yamllint; do
  line=$(awk -v p="${pin}" '$1 == p' "${TMP}/list.txt")
  [[ -n "${line}" ]] || fail "pin '${pin}' not in registry"
  cur=$(awk '{print $2}' <<<"${line}")
  [[ -n "${cur}" && "${cur}" != "?" ]] || fail "pin '${pin}' has no current value (extraction regex drifted?)"
done
pass "$(wc -l < "${TMP}/list.txt") pins registered, all with a current value"

# --- (2) extraction agrees with the files it reads (cosign vs FG-041) ---
say "2. extracted values agree with the repo"
cos=$(awk '$1 == "cosign" {print $2}' "${TMP}/list.txt")
fg041=$(sed -nE 's/^EXPECTED_PIN="v?([^"]+)"/\1/p' tests/acceptance/test_FG_041_cosign-v2.6.5-pin.sh)
[[ "${cos}" == "${fg041}" ]] || fail "cosign registry value ${cos} != FG-041 EXPECTED_PIN ${fg041}"
ne=$(awk '$1 == "node_exporter" {print $2}' "${TMP}/list.txt")
grep -qE "^ARG NODE_EXPORTER_VERSION=v${ne//./\\.}\$" images/node-exporter-scratch-trixie/Dockerfile \
  || fail "node_exporter registry value ${ne} not the Dockerfile ARG"
had=$(awk '$1 == "hadolint" {print $2}' "${TMP}/list.txt")
ci_had=$(grep -hoE 'hadolint/hadolint:[^ ]+' .github/workflows/*.yml | sort -u)
[[ "${ci_had}" == "hadolint/hadolint:v${had}-debian" ]] \
  || fail "CI must lint with the registered hadolint ${had}, workflows use: ${ci_had//$'\n'/, }"
pass "cosign=${cos} (== FG-041), node_exporter=${ne} (== Dockerfile), hadolint=${had} (== CI)"

# Helper: build a fixture where every pin's upstream == current, no advisories.
python3 - "${TMP}/list.txt" > "${TMP}/clean.json" <<'EOF'
import json, sys
vers = {}
for line in open(sys.argv[1]):
    name, cur = line.split()[:2]
    vers[name] = [cur]
print(json.dumps({"versions": vers, "advisories": {}}))
EOF

# --- (3) all current → exit 0 ---
say "3. fixture: everything current → exit 0"
python3 "${CHK}" --fixture "${TMP}/clean.json" > "${TMP}/out3.txt" 2>&1 \
  || { cat "${TMP}/out3.txt" >&2; fail "clean fixture should exit 0"; }
pass "clean fixture → exit 0"

# --- (4) newer release in the same track → behind → exit 1 ---
say "4. fixture: newer cosign v2 patch → behind → exit 1"
jq --arg c "${cos}" '.versions.cosign = [$c, "2.99.0", "3.9.9"]' "${TMP}/clean.json" > "${TMP}/behind.json"
set +e; python3 "${CHK}" --fixture "${TMP}/behind.json" > "${TMP}/out4.txt" 2>&1; rc=$?; set -e
[[ ${rc} -eq 1 ]] || { cat "${TMP}/out4.txt" >&2; fail "behind fixture should exit 1 (got ${rc})"; }
grep -E '^\| cosign .*\| behind .*2\.99\.0' "${TMP}/out4.txt" >/dev/null \
  || { cat "${TMP}/out4.txt" >&2; fail "output must name cosign as behind → 2.99.0 (same v2 track, not 3.9.9)"; }
pass "cosign behind → 2.99.0 (v3 ignored by track) → exit 1"

# --- (5) newer line only → major-available, still exit 0 ---
say "5. fixture: newer Node LTS line only → major-available → exit 0"
nodecur=$(awk '$1 == "node" {print $2}' "${TMP}/list.txt")
jq --arg n "${nodecur}" '.versions.node = [$n, "98", "99"]' "${TMP}/clean.json" > "${TMP}/major.json"
python3 "${CHK}" --fixture "${TMP}/major.json" > "${TMP}/out5.txt" 2>&1 \
  || { cat "${TMP}/out5.txt" >&2; fail "major-available alone must not fail"; }
grep -E '^\| node .*\| major-available .*98' "${TMP}/out5.txt" >/dev/null \
  || { cat "${TMP}/out5.txt" >&2; fail "node must be reported major-available → 98 (even = LTS; 99 skipped)"; }
pass "node major-available → 98 (odd 99 skipped), exit 0"

# --- (6) advisory on the pinned version → vulnerable → exit 1 ---
say "6. fixture: advisory on pinned hermes-agent → vulnerable → exit 1"
jq '.advisories["hermes-agent"] = ["GHSA-test-0000-0000"]' "${TMP}/clean.json" > "${TMP}/vuln.json"
set +e; python3 "${CHK}" --fixture "${TMP}/vuln.json" > "${TMP}/out6.txt" 2>&1; rc=$?; set -e
[[ ${rc} -eq 1 ]] || { cat "${TMP}/out6.txt" >&2; fail "vulnerable fixture should exit 1 (got ${rc})"; }
grep -E '^\| hermes-agent .*\| vulnerable .*GHSA-test-0000-0000' "${TMP}/out6.txt" >/dev/null \
  || { cat "${TMP}/out6.txt" >&2; fail "output must flag hermes-agent vulnerable with the advisory id"; }
pass "hermes-agent vulnerable → exit 1, advisory named"

# 6b. repo-level GitHub advisories (ergo, 2026-12-27): empty package name and
# a hyphen range 'v2.0.0-v2.19.1'. Both were silently skipped, so a HIGH DoS
# fix showed up as plain `behind`.
python3 - "${CHK}" <<'EOF' || fail "in_range / repo-level advisory handling regressed"
import importlib.util, sys
spec = importlib.util.spec_from_file_location("chk", sys.argv[1])
m = importlib.util.module_from_spec(spec)
sys.modules["chk"] = m  # dataclasses look the module up while loading
spec.loader.exec_module(m)
assert m.in_range("2.19.1", "v2.0.0-v2.19.1")
assert m.in_range("2.0.0", "v2.0.0 - v2.19.1")
assert not m.in_range("2.19.2", "v2.0.0-v2.19.1")
assert m.in_range("1.0.0", ">= 0.21.6, < 1.0.1") and not m.in_range("1.0.1", ">= 0.21.6, < 1.0.1")
src = open(sys.argv[1]).read()
assert 'name in (pkg, base, "")' in src, "empty package name must match the pin's own repo"
EOF
pass "hyphen ranges + repo-level (no package) advisories are matched"

# --- (7) scan-published covers the whole published fleet ---
say "7. scan-published --dry-run covers every discover-images entry"
bash scripts/scan-published.sh --dry-run > "${TMP}/dry.txt" || fail "scan-published --dry-run failed"
want=$(bash scripts/discover-images.sh | jq '.include | length')
got=$(grep -c '^ghcr\.io/bboortz/' "${TMP}/dry.txt" || true)
[[ "${got}" -eq "${want}" ]] || fail "scan-published would scan ${got} images, discover-images lists ${want}"
shellcheck scripts/scan-published.sh || fail "scan-published.sh not shellcheck-clean"
pass "${got}/${want} published images in scope; shellcheck clean"

# 7b. robustness learned on the first CI run (2026-12-18): 8 images "failed"
# with an empty finding list — parallel cold grype DB downloads timing out,
# and dev tags not yet published.
SP=scripts/scan-published.sh
grep -q 'grype db update' "${SP}" || fail "${SP}: must fetch the grype DB once before parallel scans"
grep -q 'GRYPE_DB_AUTO_UPDATE=false' "${SP}" || fail "${SP}: parallel scans must not re-download the DB"
grep -q 'SCAN_REGRESSION_TAG=latest' "${SP}" || fail "${SP}: unpublished dev tag must fall back to :latest"
grep -q 'error (no CVE list)' "${SP}" || fail "${SP}: a failure without CVE lines must show its error"
grep -q 'SCAN_REGRESSION_TAG' scripts/scan-regression.py || fail "scan-regression.py: SCAN_REGRESSION_TAG override missing"
grep -q 'TimeoutExpired' scripts/scan-regression.py || fail "scan-regression.py: grype timeout must be reported, not a traceback"
pass "DB pre-fetch, unpublished-tag fallback, error tails"

# --- (8) weekly workflow + make targets ---
say "8. weekly version-audit workflow + make targets"
WF=.github/workflows/version-audit.yml
[[ -f "${WF}" ]] || fail "${WF} missing"
grep -qE "cron: *['\"][0-9]+ [0-9]+ \* \* [0-6]['\"]" "${WF}" || fail "${WF}: needs a weekly cron (fixed day-of-week)"
grep -q 'workflow_dispatch' "${WF}" || fail "${WF}: needs workflow_dispatch"
grep -q 'make check-versions' "${WF}" || fail "${WF}: must run make check-versions"
grep -q 'make scan-published' "${WF}" || fail "${WF}: must run make scan-published"
grep -qE 'issues: *write' "${WF}" || fail "${WF}: needs issues: write to open the audit issue"
grep -q 'version-audit' "${WF}" || fail "${WF}: must label the issue version-audit"
if grep -E 'uses: [^@]+@' "${WF}" | grep -vE '@[0-9a-f]{40}' | grep . >/dev/null; then
  fail "${WF}: every action must be pinned to a full commit SHA"
fi
if command -v actionlint >/dev/null; then actionlint "${WF}" || fail "actionlint ${WF}"; fi
grep -qE '^check-versions:' Makefile || fail "Makefile: check-versions target missing"
grep -qE '^scan-published:' Makefile || fail "Makefile: scan-published target missing"
pass "workflow weekly + dispatch + issue; make targets present"

# --- (9) runbook documented + linked ---
say "9. runbook documented"
[[ -f docs/specs/version-audit.md ]] || fail "docs/specs/version-audit.md missing"
grep -q 'version-audit.md' memory/supply-chain.md || fail "memory/supply-chain.md must point at the runbook"
grep -q 'version-audit.md' docs/specs/docs-structure.md || fail "docs-structure.md members table must list version-audit.md"
pass "runbook present + linked"

echo
echo "FG-104 acceptance: all sections passed."
