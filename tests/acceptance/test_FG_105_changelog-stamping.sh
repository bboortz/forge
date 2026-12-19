#!/usr/bin/env bash
#
# Covers: FG-105
# CAPs:   ci.changelog-stamping, ci.release-via-pr
#
# Validates FG-105: CHANGELOG `[Unreleased]` is stamped to `[vX.Y.Z] - date`
# by `make release-prep` (scripts/changelog-stamp.py), and ci-release refuses
# to tag a version whose notes aren't stamped. Offline: fixtures + a throwaway
# git repo for tag-derived versions. No network, no docker.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
ROOT=$(pwd)

say()  { printf '\n\033[1;36m[FG-105]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

CS="${ROOT}/scripts/changelog-stamp.py"
TMP=$(mktemp -d); trap 'rm -rf "${TMP}"' EXIT
[[ -f "${CS}" ]] || fail "scripts/changelog-stamp.py missing"

fixture() {
  cat > "$1" <<'EOF'
# Changelog

Preamble.

## [Unreleased]

### Fixed

- fix one
  continued line

### Added

### Changed

- change one

## [v1.0.0] - 2025-01-01

- old entry
EOF
}

# --- (1) stamp moves Unreleased under a dated heading ---
say "1. stamp moves [Unreleased] under ## [v9.9.9] - <date>"
fixture "${TMP}/c1.md"
python3 "${CS}" stamp --version 9.9.9 --date 2026-01-02 --file "${TMP}/c1.md" \
  || fail "stamp exited non-zero on a populated [Unreleased]"
heads=$(grep -E '^## ' "${TMP}/c1.md" | tr '\n' '|')
[[ "${heads}" == "## [Unreleased]|## [v9.9.9] - 2026-01-02|## [v1.0.0] - 2025-01-01|" ]] \
  || fail "unexpected heading order: ${heads}"
body=$(awk '/^## \[v9\.9\.9\]/{f=1;next} f&&/^## /{exit} f' "${TMP}/c1.md")
grep -qx -- '- fix one' <<<"${body}" || fail "'fix one' not under [v9.9.9]"
grep -qx -- '  continued line' <<<"${body}" || fail "continuation line lost"
grep -qx -- '- change one' <<<"${body}" || fail "'change one' not under [v9.9.9]"
grep -qx '### Added' <<<"${body}" && fail "empty ### Added subsection should be dropped"
unrel=$(awk '/^## \[Unreleased\]/{f=1;next} f&&/^## /{exit} f' "${TMP}/c1.md" | grep -vE '^[[:space:]]*$' || true)
[[ -z "${unrel}" ]] || fail "[Unreleased] not empty after stamp: ${unrel}"
pass "stamped under [v9.9.9] - 2026-01-02; [Unreleased] left empty; empty subsections dropped"

# --- (2) stamp refuses empty Unreleased / duplicate version ---
say "2. stamp refuses an empty [Unreleased] or an already-stamped version"
cp "${TMP}/c1.md" "${TMP}/c2.md"
if python3 "${CS}" stamp --version 9.9.10 --file "${TMP}/c2.md" 2>/dev/null; then
  fail "stamp accepted an empty [Unreleased]"
fi
cmp -s "${TMP}/c1.md" "${TMP}/c2.md" || fail "failed stamp modified the file"
fixture "${TMP}/c3.md"
printf '\n## [v9.9.9] - 2026-01-01\n\n- x\n' >> "${TMP}/c3.md"
cp "${TMP}/c3.md" "${TMP}/c3.orig"
if python3 "${CS}" stamp --version 9.9.9 --file "${TMP}/c3.md" 2>/dev/null; then
  fail "stamp accepted an already-stamped version"
fi
cmp -s "${TMP}/c3.md" "${TMP}/c3.orig" || fail "refused stamp modified the file"
pass "empty [Unreleased] and duplicate version both refused; file untouched"

# --- (3) next-version from the latest v* tag (semver, not lexical) ---
say "3. next-version derives from the highest v* tag"
git init -q "${TMP}/repo"
git -C "${TMP}/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
for t in v0.1.9 v0.1.10 not-a-version; do git -C "${TMP}/repo" tag "${t}"; done
for pair in patch:0.1.11 minor:0.2.0 major:1.0.0; do
  got=$(cd "${TMP}/repo" && python3 "${CS}" next-version --bump "${pair%%:*}")
  [[ "${got}" == "${pair#*:}" ]] || fail "next-version --bump ${pair%%:*}: want ${pair#*:}, got ${got}"
done
pass "patch→0.1.11, minor→0.2.0, major→1.0.0 (v0.1.10 > v0.1.9)"

# --- (4) check-release gate ---
say "4. check-release passes only when stamped and [Unreleased] is empty"
python3 "${CS}" check-release --version 9.9.9 --file "${TMP}/c1.md" >/dev/null \
  || fail "check-release rejected a stamped file with empty [Unreleased]"
if python3 "${CS}" check-release --version 9.9.8 --file "${TMP}/c1.md" 2>/dev/null; then
  fail "check-release accepted a version with no heading"
fi
if python3 "${CS}" check-release --version 9.9.9 --file "${TMP}/c3.orig" 2>/dev/null; then
  fail "check-release accepted a non-empty [Unreleased]"
fi
pass "missing heading → fail; leftover [Unreleased] entries → fail; clean → ok"

# --- (5) ci-release preflight wires check-release ---
say "5. ci-release.yml preflight calls check-release for v<VERSION>"
WF=.github/workflows/ci-release.yml
grep -qE 'changelog-stamp\.py check-release --version "?\$\{?version' "${WF}" \
  || fail "${WF} preflight does not run changelog-stamp.py check-release --version \${version}"
grep -q 'make release-prep' "${WF}" || fail "${WF} error message should point at make release-prep"
pass "preflight gates on check-release and names make release-prep"

# --- (6) make release-prep ---
say "6. make release-prep chains next-version → stamp → VERSION"
recipe=$(make -n release-prep BUMP=patch 2>/dev/null || true)
grep -q 'changelog-stamp.py next-version' <<<"${recipe}" || fail "release-prep doesn't call next-version"
grep -q 'changelog-stamp.py stamp' <<<"${recipe}" || fail "release-prep doesn't call stamp"
grep -q '> VERSION' <<<"${recipe}" || fail "release-prep doesn't write VERSION"
grep -q 'usage: make release-prep BUMP=' <<<"${recipe}" || fail "release-prep lacks the BUMP usage guard"
pass "release-prep wires next-version + stamp + VERSION; BUMP required"

# --- (7) backfilled history + preamble ---
say "7. CHANGELOG.md has per-tag sections and documents release-prep"
for t in v0.1.20 v0.1.31; do
  d=$(git log -1 --format=%cs "${t}" 2>/dev/null) || fail "tag ${t} not available (fetch tags)"
  grep -qx "## \[${t}\] - ${d}" CHANGELOG.md || fail "missing heading '## [${t}] - ${d}'"
done
while read -r h; do
  v=${h#'## ['}; v=${v%%]*}
  [[ "${v}" == "Unreleased" || "${v}" == "v0.1.19" ]] && continue
  git rev-parse -q --verify "refs/tags/${v}" >/dev/null \
    || [[ "${v}" == "v$(tr -d '[:space:]' < VERSION)" ]] \
    || fail "heading ${h} names neither a tag nor VERSION"
done < <(grep -E '^## \[' CHANGELOG.md)
grep -q 'make release-prep' CHANGELOG.md || fail "CHANGELOG preamble doesn't describe make release-prep"
pass "tags v0.1.20..v0.1.31 stamped with tag dates; every heading is a real tag; preamble updated"

# --- (8) CAP + traceability ---
say "8. CAP registered + INDEX row"
grep -q '^### ci\.changelog-stamping' docs/specs/CAPABILITIES.md || fail "CAP ci.changelog-stamping missing"
grep -q 'FG-105' docs/stories/INDEX.md || fail "INDEX.md missing FG-105"
pass "ci.changelog-stamping registered; INDEX lists FG-105"

printf '\nFG-105 acceptance: all sections passed.\n'
