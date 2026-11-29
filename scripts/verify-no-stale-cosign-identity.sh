#!/usr/bin/env bash
# FG-094 — commit-time grep gate against the pre-FG-094 cosign identity.
#
# Scheduled workflows under GHA sign with GITHUB_REF = the default branch's
# ref. SH-029 flipped forge's default to `dev`, so every image signed since
# then carries `…/build.yml@refs/heads/dev`. The documented verify command
# (previously `--certificate-identity …/build.yml@refs/heads/main`) could not
# resolve against any live image. FG-094 switched the documented command to
# `--certificate-identity-regexp '…/build.yml@refs/heads/.*'`. This gate
# stops the legacy exact-match string from re-entering the tree.
#
# Zero network cost — pure git-grep over tracked files.
# Allowlisted files legitimately carry the string as historical context
# (this story + plan) or implement the gate itself.
#
# Allowlist is kept in sync with the matching list in
# `tests/acceptance/test_FG_094_cosign-identity-regex.sh`.

set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

# shellcheck disable=SC2016
# Pattern is intentionally a literal string — regex metachars escaped for
# git grep's extended-regex mode.
PATTERN='build\.yml@refs/heads/main'

# Files that are ALLOWED to carry the literal string.
ALLOWLIST=(
  'docs/stories/FG-094-cosign-identity-regex.md'
  'docs/plan/FG-094-cosign-identity-regex-plan.md'
  'scripts/verify-no-stale-cosign-identity.sh'
  'tests/acceptance/test_FG_094_cosign-identity-regex.sh'
)

# Collect tracked-file hits from git-grep. `|| true` because exit 1 on
# zero matches is the healthy case.
tracked_hits="$(git grep -l -E "${PATTERN}" 2>/dev/null || true)"

# Also scan untracked-but-not-ignored files so a staged-but-not-committed
# new file with the legacy string still trips the gate pre-commit.
untracked_hits="$(
  git ls-files --others --exclude-standard \
    | xargs -r -I{} grep -l -E "${PATTERN}" {} 2>/dev/null \
    || true
)"

all_hits="$(printf '%s\n%s\n' "${tracked_hits}" "${untracked_hits}" | sort -u | sed '/^$/d')"

unexpected=""
if [[ -n "${all_hits}" ]]; then
  while IFS= read -r f; do
    allowed=0
    for a in "${ALLOWLIST[@]}"; do
      [[ "${f}" == "${a}" ]] && { allowed=1; break; }
    done
    [[ ${allowed} -eq 0 ]] && unexpected+="${f}"$'\n'
  done <<<"${all_hits}"
fi

if [[ -n "${unexpected}" ]]; then
  printf '✗ verify-no-stale-cosign-identity: pre-FG-094 identity string found in:\n%s' "${unexpected}" >&2
  printf '\n  Fix: replace the exact identity with the regex form —\n' >&2
  printf '    --certificate-identity-regexp '\''^https://github\\.com/bboortz/forge/\\.github/workflows/build\\.yml@refs/heads/.*$'\''\n' >&2
  printf '  See docs/stories/FG-094-cosign-identity-regex.md.\n' >&2
  exit 1
fi

echo "verify-no-stale-cosign-identity: ok (0 stale sites outside allowlist)"
