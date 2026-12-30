#!/usr/bin/env bash
#
# Covers: FG-091 / SH-042 / SH-064 / SH-065
# CAPs:   tier.hook-commit, tier.hook-push
#
# FG-091 (forge-side of shepherd SH-042, amended by SH-064/SH-065): canonical
# fleet-tier Makefile wrappers `hook-commit` (~15 s budget) + `hook-push`
# (~30 s budget). Forge keeps its native step names inside repo-local
# COMMIT_STEPS / PUSH_STEPS variables (lint + secret-scan-staged for commit;
# lint + check-docs for push). The whole-repo verify-* doc chains and the
# heavy scope-aware acceptance tier (check-smart-strict) moved off the hook
# tiers entirely — verify-* reaches push only via check-docs, and
# check-smart-strict now runs in ci-branch. No step renames; no workflow edits.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-091]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

# -----------------------------------------------------------------------------
# Section 1 — hook-commit + hook-push declared .PHONY
# -----------------------------------------------------------------------------
say "1. .PHONY includes hook-commit + hook-push"

# Fold logical .PHONY lines (handle line continuations) and search for tokens.
phony=$(awk '/^\.PHONY:/{flag=1} flag{printf "%s ", $0; if ($0 !~ /\\$/) {print ""; flag=0}}' Makefile)
printf '%s' "${phony}" | grep -F 'hook-commit' >/dev/null \
  || fail ".PHONY does not declare hook-commit"
pass ".PHONY declares hook-commit"
printf '%s' "${phony}" | grep -F 'hook-push' >/dev/null \
  || fail ".PHONY does not declare hook-push"
pass ".PHONY declares hook-push"

# -----------------------------------------------------------------------------
# Section 2 — dry-run resolves without executing recipes
# -----------------------------------------------------------------------------
say "2. make -n hook-commit + make -n hook-push resolve (rc 0)"

make -n hook-commit >/dev/null 2>&1 || fail "make -n hook-commit returned non-zero"
pass "make -n hook-commit rc 0"
make -n hook-push >/dev/null 2>&1 || fail "make -n hook-push returned non-zero"
pass "make -n hook-push rc 0"

# -----------------------------------------------------------------------------
# Section 3 — hook-commit dry-run invokes forge's commit steps
# -----------------------------------------------------------------------------
say "3. hook-commit dry-run expands lint + secret-scan-staged"

out_commit=$(make -n hook-commit 2>&1)

# lint target recipe expands to hadolint / shellcheck / yamllint markers.
grep -Fq 'hadolint'                         <<<"${out_commit}" \
  || fail "hook-commit dry-run missing lint marker (hadolint)"
pass "hook-commit → lint (hadolint marker present)"

grep -Fq 'scripts/secret-scan.sh staged'      <<<"${out_commit}" \
  || fail "hook-commit dry-run missing secret-scan-staged (secret-scan.sh staged)"
pass "hook-commit → secret-scan-staged (secret-scan.sh staged)"

# SH-065: whole-repo verify-* doc chains must NOT run at commit — they reach
# push only through check-docs (or ci-branch).
grep -Fq 'scripts/verify-sid-pins.sh'       <<<"${out_commit}" \
  && fail "hook-commit dry-run must NOT run verify-sid-pins.sh at commit (moved to push via check-docs)"
pass "hook-commit → no verify-sid-pins (moved to push)"

grep -Fq 'scripts/verify-traceability.sh'   <<<"${out_commit}" \
  && fail "hook-commit dry-run must NOT run verify-traceability.sh at commit (moved to push via check-docs)"
pass "hook-commit → no verify-traceability (moved to push)"

# -----------------------------------------------------------------------------
# Section 4 — hook-push dry-run invokes forge's push steps
# -----------------------------------------------------------------------------
say "4. hook-push dry-run expands lint + check-docs (no check-smart-strict)"

out_push=$(make -n hook-push 2>&1)
grep -Fq 'hadolint'                          <<<"${out_push}" \
  || fail "hook-push dry-run missing lint marker (hadolint)"
pass "hook-push → lint (hadolint marker present)"

grep -Fq 'scripts/verify-traceability.sh'    <<<"${out_push}" \
  || fail "hook-push dry-run missing check-docs delegate verify-traceability.sh"
pass "hook-push → check-docs → verify-traceability.sh"

grep -Fq 'scripts/smart-check.sh'            <<<"${out_push}" \
  && fail "hook-push dry-run must NOT run smart-check.sh at push (check-smart-strict moved to ci-branch)"
pass "hook-push → no check-smart-strict (moved to ci-branch)"

# -----------------------------------------------------------------------------
# Section 5 — docs link resolves (story + plan)
# -----------------------------------------------------------------------------
say "5. story + plan docs exist"

[[ -f docs/stories/FG-091-hook-tiers.md ]] \
  || fail "missing docs/stories/FG-091-hook-tiers.md"
pass "docs/stories/FG-091-hook-tiers.md present"

[[ -f docs/plan/FG-091-hook-tiers-plan.md ]] \
  || fail "missing docs/plan/FG-091-hook-tiers-plan.md"
pass "docs/plan/FG-091-hook-tiers-plan.md present"

# -----------------------------------------------------------------------------
# Section 6 — CAPs registered
# -----------------------------------------------------------------------------
say "6. docs/specs/CAPABILITIES.md registers the two FG-091 CAPs"

grep -Eq '^### tier\.hook-commit' docs/specs/CAPABILITIES.md \
  || fail "docs/specs/CAPABILITIES.md missing ### tier.hook-commit"
pass "tier.hook-commit registered"

grep -Eq '^### tier\.hook-push' docs/specs/CAPABILITIES.md \
  || fail "docs/specs/CAPABILITIES.md missing ### tier.hook-push"
pass "tier.hook-push registered"

# -----------------------------------------------------------------------------
# Section 7 — INDEX lists FG-091
# -----------------------------------------------------------------------------
say "7. docs/stories/INDEX.md lists FG-091"
grep -Fq 'FG-091' docs/stories/INDEX.md \
  || fail "docs/stories/INDEX.md missing FG-091 row"
pass "INDEX includes FG-091"

echo
echo "FG-091 acceptance: all sections passed."
