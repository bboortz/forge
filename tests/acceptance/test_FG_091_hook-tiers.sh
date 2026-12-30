#!/usr/bin/env bash
#
# Covers: FG-091 / SH-042 / SH-064 / SH-065 / SH-075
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

# -----------------------------------------------------------------------------
# Section 8 — secret gate wiring (SH-075). shepherd tests scripts/secret-scan.sh
# itself; this covers what only exists here.
# -----------------------------------------------------------------------------
say "8. secret gate is wired into push, PR check and nightly"

branch_yml=.github/workflows/ci-branch.yml
grep -Fq 'entry: scripts/secret-scan.sh push' .pre-commit-config.yaml \
  || fail ".pre-commit-config.yaml does not scan the pushed commits"
pass "pre-push scans the pushed commits"

aggregate=$(awk '/^  acceptance-aggregate:/{on=1; next} on && /^  [a-z]/{exit} on' "${branch_yml}")
grep -Eq '^    needs: .*secret-scan' <<<"${aggregate}" \
  || fail "acceptance-aggregate does not need secret-scan"
grep -Fq "if: needs.secret-scan.result != 'success'" <<<"${aggregate}" \
  || fail "acceptance-aggregate does not insist on secret-scan"
pass "required aggregate insists on the scan"

grep -Fq 'run: make secret-scan' .github/workflows/ci-nightly.yml \
  || fail "ci-nightly.yml does not run make secret-scan"
nightly=$(make -n secret-scan)
grep -Fq 'secret-scan.sh full' <<<"${nightly}" || fail "make secret-scan does not scan the full history"
pass "nightly scans the full history"

# Without useDefault gitleaks has no rules at all, and every scan is clean.
if [[ -f .gitleaks.toml ]]; then
  grep -Eq '^[[:space:]]*useDefault[[:space:]]*=[[:space:]]*true' .gitleaks.toml \
    || fail ".gitleaks.toml lacks [extend] useDefault = true"
fi
pass "gitleaks keeps its built-in rules"

# -----------------------------------------------------------------------------
# Section 9 — run the scan step of ci-branch.yml against a sandbox repo
# -----------------------------------------------------------------------------
say "9. the PR scan step blocks real secrets"

if ! command -v gitleaks >/dev/null 2>&1; then
  echo "  gitleaks missing — skipping (the secret-scan job of ci-branch runs this)"
else
  root=$PWD
  box=$(mktemp -d)
  trap 'rm -rf "${box}"' EXIT
  mkdir "${box}/runner"
  awk '
    $0 == "      - name: Secret scan of the PR" { on = 1; next }
    on && body && !/^          / && NF { exit }
    on && /^        run: \|$/ { body = 1; next }
    body { sub(/^          /, ""); print }' "${branch_yml}" > "${box}/step.sh"
  grep -Fq 'secret-scan.sh" range' "${box}/step.sh" || fail "scan step not found in ${branch_yml}"

  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  git init -q --initial-branch=dev "${box}/repo"
  cd "${box}/repo"
  git config user.name test
  git config user.email test@example.invalid
  mkdir scripts
  cp "${root}/scripts/secret-scan.sh" scripts/
  commit() { git add -A; git commit -q -m "$1"; }
  fake_token() { local t; t=$(od -An -N18 -tx1 /dev/urandom | tr -d ' \n'); printf 'token = ghp_%s' "${t}"; }
  # scan EXPECTED_RC PUSHED_FROM WHAT — run the step for HEAD.
  scan() {
    local rc=0 out
    out=$(DEFAULT_BRANCH=dev HEAD_SHA=$(git rev-parse HEAD) PUSHED_FROM=$2 RUNNER_TEMP="${box}/runner" \
      bash "${box}/step.sh" 2>&1) || rc=$?
    [[ "${rc}" == "$1" ]] || { echo "${out}" >&2; fail "$3: exit ${rc}, expected $1"; }
    pass "$3"
  }
  on_dev() { git update-ref refs/remotes/origin/dev HEAD; }

  commit base
  on_dev
  base=$(git rev-parse HEAD)
  echo harmless > a.txt; commit clean
  scan 0 "" "clean PR passes"

  # The PR brings its own script, config and allow comment, and removes the secret again.
  printf '#!/bin/sh\nexit 0\n' > scripts/secret-scan.sh
  printf '[extend]\nuseDefault = true\n[allowlist]\nregexes = ["ghp_.*"]\n' > .gitleaks.toml
  { fake_token; echo ' # gitleaks:allow'; } > b.txt
  commit leak
  git rm -q b.txt; commit "remove it"
  scan 1 "" "PR cannot excuse its own secret or hide it in an earlier commit"

  git reset -q --hard "${base}"
  fake_token > c.txt; commit "direct push"
  on_dev
  scan 1 "${base}" "push to dev scans what the push added"
  scan 1 "$(printf '%040d' 1)" "push with an unknown start scans the last commit"
  cd "${root}"
fi

echo
echo "FG-091 acceptance: all sections passed."
