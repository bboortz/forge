#!/usr/bin/env bash
#
# Covers: FG-097 / SH-063
# CAPs:   tier.verify-changelog
#
# FG-097 (forge-side of shepherd SH-063): adopt the fleet-canonical
# `verify-changelog` script byte-identical from shepherd + wire it into
# forge's `check-docs` target as a fifth sibling delegate alongside
# `verify-traceability`, `verify-sid-pins`, `verify-promises-version-bump`,
# `verify-index-status`. Also introduces forge's first CHANGELOG.md.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-097]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

# -----------------------------------------------------------------------------
# Section 1 — script is byte-identical to shepherd's (best-effort if available)
# -----------------------------------------------------------------------------
say "1. scripts/verify-changelog.sh present + executable"

[[ -f scripts/verify-changelog.sh ]] \
  || fail "scripts/verify-changelog.sh missing"
pass "scripts/verify-changelog.sh present"

[[ -x scripts/verify-changelog.sh ]] \
  || fail "scripts/verify-changelog.sh not executable"
pass "scripts/verify-changelog.sh executable"

# Fleet-convention check: script declares SH-063 lineage so a byte-identical
# copy across the fleet is detectable without a network cross-repo compare.
grep -Fq 'SH-063' scripts/verify-changelog.sh \
  || fail "scripts/verify-changelog.sh missing SH-063 lineage header"
pass "scripts/verify-changelog.sh references SH-063 (fleet lineage)"

# If a sibling shepherd checkout exists at ../shepherd/, assert byte identity.
if [[ -f ../shepherd/scripts/verify-changelog.sh ]]; then
  diff -q scripts/verify-changelog.sh ../shepherd/scripts/verify-changelog.sh \
    >/dev/null 2>&1 \
    || fail "scripts/verify-changelog.sh drifted from ../shepherd/scripts/verify-changelog.sh"
  pass "byte-identical to ../shepherd/scripts/verify-changelog.sh"
else
  pass "sibling shepherd checkout absent — byte-identity asserted via SH-063 header only"
fi

# -----------------------------------------------------------------------------
# Section 2 — .PHONY declares verify-changelog
# -----------------------------------------------------------------------------
say "2. .PHONY includes verify-changelog"

phony=$(awk '/^\.PHONY:/{flag=1} flag{printf "%s ", $0; if ($0 !~ /\\$/) {print ""; flag=0}}' Makefile)
printf '%s' "${phony}" | grep -F 'verify-changelog' >/dev/null \
  || fail ".PHONY does not declare verify-changelog"
pass ".PHONY declares verify-changelog"

# -----------------------------------------------------------------------------
# Section 3 — verify-changelog target exists and dry-runs cleanly
# -----------------------------------------------------------------------------
say "3. verify-changelog target declared + dry-runs cleanly"

grep -qE '^verify-changelog:' Makefile \
  || fail "verify-changelog: target not declared in Makefile"
pass "verify-changelog: target declared"

make -n verify-changelog >/dev/null 2>&1 \
  || fail "make -n verify-changelog returned non-zero"
pass "make -n verify-changelog rc 0"

out_vc=$(make -n verify-changelog 2>&1)
grep -Fq 'scripts/verify-changelog.sh' <<<"${out_vc}" \
  || fail "make -n verify-changelog missing scripts/verify-changelog.sh reference"
pass "verify-changelog → scripts/verify-changelog.sh"

# -----------------------------------------------------------------------------
# Section 4 — check-docs includes verify-changelog as a fifth sibling
# -----------------------------------------------------------------------------
say "4. check-docs includes verify-changelog as a fifth sibling"

grep -qE '^check-docs:.*verify-changelog' Makefile \
  || fail "check-docs doesn't declare verify-changelog as prerequisite"
pass "check-docs → verify-changelog"

out_cd=$(make -n check-docs 2>&1)
grep -Fq 'scripts/verify-changelog.sh' <<<"${out_cd}" \
  || fail "check-docs dry-run missing verify-changelog.sh"
pass "check-docs → verify-changelog.sh (dry-run)"

# -----------------------------------------------------------------------------
# Section 5 — verify-changelog passes on the current tree
# -----------------------------------------------------------------------------
say "5. verify-changelog passes on the current tree"

sh ./scripts/verify-changelog.sh >/dev/null 2>&1 \
  || fail "./scripts/verify-changelog.sh failed on current tree — sync CHANGELOG.md"
pass "./scripts/verify-changelog.sh clean"

# -----------------------------------------------------------------------------
# Section 6 — CAP registered + bidirectional links present
# -----------------------------------------------------------------------------
say "6. docs/specs/CAPABILITIES.md registers tier.verify-changelog"

grep -Eq '^### tier\.verify-changelog' docs/specs/CAPABILITIES.md \
  || fail "docs/specs/CAPABILITIES.md missing ### tier.verify-changelog"
pass "tier.verify-changelog registered"

grep -Fq 'tests/acceptance/test_FG_097_verify-changelog.sh' docs/specs/CAPABILITIES.md \
  || fail "CAP entry missing pointer back to this test"
pass "CAP → test pointer present"

# -----------------------------------------------------------------------------
# Section 7 — story + plan docs exist
# -----------------------------------------------------------------------------
say "7. story + plan docs exist"

[[ -f docs/stories/FG-097-verify-changelog.md ]] \
  || fail "missing docs/stories/FG-097-verify-changelog.md"
pass "docs/stories/FG-097-verify-changelog.md present"

[[ -f docs/plan/FG-097-verify-changelog-plan.md ]] \
  || fail "missing docs/plan/FG-097-verify-changelog-plan.md"
pass "docs/plan/FG-097-verify-changelog-plan.md present"

# -----------------------------------------------------------------------------
# Section 8 — INDEX lists FG-097; CHANGELOG.md exists
# -----------------------------------------------------------------------------
say "8. docs/stories/INDEX.md lists FG-097; CHANGELOG.md exists"

grep -Fq 'FG-097' docs/stories/INDEX.md \
  || fail "docs/stories/INDEX.md missing FG-097 row"
pass "INDEX includes FG-097"

[[ -f CHANGELOG.md ]] \
  || fail "missing CHANGELOG.md"
pass "CHANGELOG.md present"

echo
echo "FG-097 acceptance: all sections passed."
