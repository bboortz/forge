#!/usr/bin/env bash
#
# Covers: FG-094
# CAPs:   sign.cert-identity-regex arch.verify-no-stale-cosign-identity ci.verify-published-nightly
#
# FG-094: documented cosign-verify identity switches from exact
# @refs/heads/main to --certificate-identity-regexp '…/build.yml@refs/heads/.*'.
# Adds commit-time grep gate `verify-no-stale-cosign-identity` + nightly
# `verify-published` cosign-verify matrix.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-094]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

# Allowlist mirrors scripts/verify-no-stale-cosign-identity.sh. Files that are
# ALLOWED to carry the literal string either because they are historical/context
# references (this story + plan) or because they implement the gate itself.
ALLOWLIST=(
  'docs/stories/FG-094-cosign-identity-regex.md'
  'docs/plan/FG-094-cosign-identity-regex-plan.md'
  'scripts/verify-no-stale-cosign-identity.sh'
  'tests/acceptance/test_FG_094_cosign-identity-regex.sh'
)

# -----------------------------------------------------------------------------
# Section 1 — README documents the regex form
# -----------------------------------------------------------------------------
say "1. README documents --certificate-identity-regexp"

grep -Fq -- '--certificate-identity-regexp' README.md \
  || fail "README.md does not mention --certificate-identity-regexp"
pass "README.md uses --certificate-identity-regexp"

if grep -Fq 'build.yml@refs/heads/main' README.md; then
  fail "README.md still contains build.yml@refs/heads/main"
fi
pass "README.md free of legacy @refs/heads/main identity"

# -----------------------------------------------------------------------------
# Section 2 — zero stale sites outside the allowlist
# -----------------------------------------------------------------------------
say "2. zero stale @refs/heads/main sites in tracked files (outside allowlist)"

stale_hits=$(git grep -l 'build\.yml@refs/heads/main' -- ':!*.cache/*' 2>/dev/null || true)
stale_unexpected=""
if [[ -n "${stale_hits}" ]]; then
  while IFS= read -r f; do
    allowed=0
    for a in "${ALLOWLIST[@]}"; do
      [[ "$f" == "$a" ]] && { allowed=1; break; }
    done
    if [[ $allowed -eq 0 ]]; then
      stale_unexpected+="${f}"$'\n'
    fi
  done <<<"${stale_hits}"
fi
if [[ -n "${stale_unexpected}" ]]; then
  printf '  unexpected stale hits:\n%s\n' "${stale_unexpected}" >&2
  fail "files outside the allowlist still carry build.yml@refs/heads/main"
fi
pass "only allowlisted files carry the legacy identity string"

# -----------------------------------------------------------------------------
# Section 3 — gate fires on a reintroduced sentinel
# -----------------------------------------------------------------------------
say "3. verify-no-stale-cosign-identity fires on reintroduction"

sentinel_file="$(mktemp -p . FG094-sentinel.XXXXXX.md)"
trap 'rm -f "${sentinel_file}"' EXIT

cat >"${sentinel_file}" <<'EOF'
# FG-094 sentinel — must NOT land on dev
# Line below carries the legacy cosign identity; the gate must reject it.
# Example: build.yml@refs/heads/main
EOF

set +e
out=$(bash scripts/verify-no-stale-cosign-identity.sh 2>&1)
rc=$?
set -e

if [[ $rc -eq 0 ]]; then
  echo "${out}" >&2
  fail "gate returned 0 even though the sentinel file was present"
fi
grep -Fq "${sentinel_file#./}" <<<"${out}" \
  || { echo "${out}" >&2; fail "gate output didn't name the sentinel path"; }
pass "gate rejects the reintroduced sentinel"

rm -f "${sentinel_file}"
trap - EXIT

# -----------------------------------------------------------------------------
# Section 4 — gate passes on a clean HEAD
# -----------------------------------------------------------------------------
say "4. verify-no-stale-cosign-identity passes on clean HEAD"

bash scripts/verify-no-stale-cosign-identity.sh >/dev/null \
  || fail "gate failed on clean HEAD"
pass "gate exits 0 on clean HEAD"

# -----------------------------------------------------------------------------
# Section 5 — gate is wired into test-fast
# -----------------------------------------------------------------------------
say "5. verify-no-stale-cosign-identity is wired into test-fast"

out=$(make -n test-fast 2>&1)
grep -Fq 'scripts/verify-no-stale-cosign-identity.sh' <<<"${out}" \
  || fail "make -n test-fast doesn't reference verify-no-stale-cosign-identity.sh"
pass "test-fast → verify-no-stale-cosign-identity.sh"

# -----------------------------------------------------------------------------
# Section 6 — ci-nightly declares a verify-published matrix job
# -----------------------------------------------------------------------------
say "6. ci-nightly declares verify-published matrix"

grep -Eq '^\s*verify-published:' .github/workflows/ci-nightly.yml \
  || fail "ci-nightly.yml missing verify-published: job"
pass "ci-nightly.yml declares verify-published:"

grep -Fq 'discover-images.sh' .github/workflows/ci-nightly.yml \
  || fail "ci-nightly.yml's verify-published job doesn't call discover-images.sh"
pass "verify-published matrix sourced from discover-images.sh"

grep -Fq 'scripts/verify-published.sh' .github/workflows/ci-nightly.yml \
  || fail "ci-nightly.yml's verify-published job doesn't call scripts/verify-published.sh"
pass "verify-published step calls scripts/verify-published.sh"

grep -Fq -- '--certificate-identity-regexp' scripts/verify-published.sh \
  || fail "scripts/verify-published.sh doesn't use --certificate-identity-regexp"
pass "verify-published.sh uses --certificate-identity-regexp"

# -----------------------------------------------------------------------------
# Section 7 — PUBLISHED=1 live-verify (opt-in, matches the real subject)
# -----------------------------------------------------------------------------
say "7. documented regex matches live subject (PUBLISHED=1 only)"

if [[ "${PUBLISHED:-0}" != "1" ]]; then
  pass "skipped (PUBLISHED=1 to opt in)"
else
  command -v cosign >/dev/null || fail "PUBLISHED=1 but cosign not installed"
  regex='^https://github\.com/bboortz/forge/\.github/workflows/build\.yml@refs/heads/.*$'
  issuer='https://token.actions.githubusercontent.com'
  image="${FG094_PROBE_IMAGE:-ghcr.io/bboortz/base/python-slim-trixie:latest}"
  cosign verify \
    --certificate-identity-regexp "${regex}" \
    --certificate-oidc-issuer "${issuer}" \
    "${image}" >/dev/null \
    || fail "cosign verify failed on ${image} with the documented regex"
  pass "cosign verify ok on ${image}"
fi

# -----------------------------------------------------------------------------
# Section 8 — CAPs registered + bidirectionally linked
# -----------------------------------------------------------------------------
say "8. CAPs registered in docs/specs/CAPABILITIES.md"

for cap in sign.cert-identity-regex arch.verify-no-stale-cosign-identity ci.verify-published-nightly; do
  grep -Eq "^### ${cap//./\\.}\$" docs/specs/CAPABILITIES.md \
    || fail "docs/specs/CAPABILITIES.md missing ### ${cap}"
  pass "CAPABILITIES.md registers ${cap}"
done

# Every new CAP entry points back at this test (bidirectional link).
for cap in sign.cert-identity-regex arch.verify-no-stale-cosign-identity ci.verify-published-nightly; do
  awk -v cap="### ${cap}" '
    $0 == cap {flag=1; next}
    /^### / {flag=0}
    flag {print}
  ' docs/specs/CAPABILITIES.md | grep -F 'test_FG_094_cosign-identity-regex.sh' >/dev/null \
    || fail "CAP ${cap} entry doesn't link back to test_FG_094_cosign-identity-regex.sh"
  pass "${cap} ↔ test_FG_094_cosign-identity-regex.sh"
done

bash scripts/verify-traceability.sh >/dev/null \
  || fail "make verify-traceability failed"
pass "verify-traceability exits 0"

# -----------------------------------------------------------------------------
# Section 9 — story + plan + INDEX
# -----------------------------------------------------------------------------
say "9. story + plan + INDEX present"

[[ -f docs/stories/FG-094-cosign-identity-regex.md ]] \
  || fail "missing docs/stories/FG-094-cosign-identity-regex.md"
pass "story present"

[[ -f docs/plan/FG-094-cosign-identity-regex-plan.md ]] \
  || fail "missing docs/plan/FG-094-cosign-identity-regex-plan.md"
pass "plan present"

grep -Fq 'FG-094' docs/stories/INDEX.md \
  || fail "docs/stories/INDEX.md missing FG-094 row"
pass "INDEX includes FG-094"

# Pending-release tag (2026-12-18: hermes :1.0.7 / node-exporter :1.13 were
# bumped on dev, nightly verify-published went red until the release).
# Fallback to :latest only when main's tag differs; same tag missing = real fail.
say "pending-release tags fall back to :latest only when main's tag differs"
VP=scripts/verify-published.sh
grep -q 'origin/main:images/' "${VP}" || fail "${VP}: must compare against main's image.yaml tag"
# shellcheck disable=SC2016  # literal source text, not an expansion
grep -q '"${main_tag}" != "${tag}"' "${VP}" || fail "${VP}: fallback must require main tag != dev tag"
grep -q '::warning::' "${VP}" || fail "${VP}: fallback must surface a ::warning:: annotation"
shellcheck "${VP}" || fail "${VP} not shellcheck-clean"
pass "verify-published handles tags pending release; strict otherwise"

echo
echo "FG-094 acceptance: all sections passed."
