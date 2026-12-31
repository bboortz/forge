#!/usr/bin/env bash
#
# Covers: FG-021 (buildx cache) + FG-022 (grype DB cache)
# CAPs:   tooling.ci-build-cache, build.pr-ci
#
# Shared acceptance test — both FGs ship in the same PR and both touch
# only workflows + scripts/build-image.sh. We validate via static
# inspection + dry-run of the build script.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-021/022]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }

# -----------------------------------------------------------------------------
# Section 1 — build-image.sh falls back to classic docker build without envs
# -----------------------------------------------------------------------------
say "1. build-image.sh uses docker build when BUILDX_CACHE_* / FORGE_CACHE_* unset"
unset BUILDX_CACHE_FROM BUILDX_CACHE_TO FORGE_CACHE_FROM_PREFIX FORGE_CACHE_PUSH
# Grep the command composition logic (doesn't require actually running a build).
grep -q 'BUILD_CMD=(docker build)' scripts/build-image.sh || {
  echo "  ✗ scripts/build-image.sh missing docker build fallback default" >&2; exit 1;
}
pass "default BUILD_CMD is docker build"

# -----------------------------------------------------------------------------
# Section 2 — build-image.sh uses buildx when BUILDX_CACHE_* set
# -----------------------------------------------------------------------------
say "2. build-image.sh switches to buildx + --cache-from/--cache-to"
grep -q 'docker buildx build --load' scripts/build-image.sh || {
  echo "  ✗ scripts/build-image.sh missing buildx branch" >&2; exit 1;
}
grep -q 'CACHE_ARGS+=.*--cache-from' scripts/build-image.sh || {
  echo "  ✗ scripts/build-image.sh missing --cache-from" >&2; exit 1;
}
grep -q 'CACHE_ARGS+=.*--cache-to' scripts/build-image.sh || {
  echo "  ✗ scripts/build-image.sh missing --cache-to" >&2; exit 1;
}
pass "buildx + --cache-from/--cache-to wired"
# A cache that cannot be saved must not fail a build whose image is done.
grep -qE '^ *BUILDX_CACHE_TO="type=registry,.*,ignore-error=true"$' scripts/build-image.sh || {
  echo "  ✗ --cache-to lacks ignore-error=true: a registry hiccup fails finished builds" >&2; exit 1;
}
pass "a failed cache export does not fail the build"

# -----------------------------------------------------------------------------
# Section 2b — derivatives with forge-local baseline fall back to docker build
# -----------------------------------------------------------------------------
say "2b. derivative with forge-local baseline skips buildx (daemon-only FROM)"
# buildx docker-container driver can't resolve FROM forge-local/..., so the
# script must fall back to classic docker build for derivatives that resolve
# their baseline to a daemon-only tag. Baseline + no-deps still use buildx.
grep -q '_HAS_LOCAL_DEP' scripts/build-image.sh || {
  echo "  ✗ scripts/build-image.sh missing local-dep fallback guard" >&2; exit 1;
}
grep -qE 'image_yaml_depends.*\| *grep ' scripts/build-image.sh || {
  echo "  ✗ fallback guard doesn't test depends_on presence" >&2; exit 1;
}
pass "forge-local baseline triggers classic docker build for derivatives"

# -----------------------------------------------------------------------------
# Section 2c — every buildx setup pulls BuildKit from the mirror
# -----------------------------------------------------------------------------
say "2c. setup-buildx-action never depends on a Docker Hub login"
# auth.docker.io answered 403 on 2026-12-24 (runs 51546329929, 51549069680);
# the action pulls BuildKit once, so one refusal failed the whole run.
missing=$(awk '
  function flush() { if (at && !ok) print at; at = "" }
  FNR == 1 || /^ *- /    { flush() }
  /uses: docker\/setup-buildx-action@/ { at = FILENAME ":" FNR; ok = 0 }
  /^ *driver-opts: image=mirror\.gcr\.io\/moby\/buildkit:/ { ok = 1 }
  END { flush() }
' .github/workflows/*.yml)
if [[ -n "${missing}" ]]; then
  echo "  ✗ setup-buildx-action without the mirror.gcr.io BuildKit image:" >&2
  echo "${missing}" >&2
  exit 1
fi
pass "every setup-buildx-action step uses mirror.gcr.io/moby/buildkit"

# -----------------------------------------------------------------------------
# Section 3 — FORGE_CACHE_FROM_PREFIX resolves per-image buildcache ref
# -----------------------------------------------------------------------------
say "3. FORGE_CACHE_FROM_PREFIX derives per-image :buildcache tag"
grep -q 'FORGE_CACHE_FROM_PREFIX' scripts/build-image.sh || {
  echo "  ✗ FORGE_CACHE_FROM_PREFIX not referenced" >&2; exit 1;
}
grep -q 'FORGE_CACHE_PUSH' scripts/build-image.sh || {
  echo "  ✗ FORGE_CACHE_PUSH not referenced" >&2; exit 1;
}
grep -q ':buildcache' scripts/build-image.sh || {
  echo "  ✗ :buildcache tag naming not present" >&2; exit 1;
}
pass "per-image buildcache tag derivation present"

# -----------------------------------------------------------------------------
# Section 4 — ci-branch.yml wires buildx + GHCR login + cache env
# -----------------------------------------------------------------------------
say "4. ci-branch.yml full-check job wires buildx + grype cache + cache env"
grep -q 'docker/setup-buildx-action' .github/workflows/ci-branch.yml \
  || { echo "  ✗ ci-branch.yml missing docker/setup-buildx-action" >&2; exit 1; }
grep -q 'docker/login-action' .github/workflows/ci-branch.yml \
  || { echo "  ✗ ci-branch.yml missing docker/login-action" >&2; exit 1; }
grep -Eq 'actions/cache@(v[0-9]+|[0-9a-f]{40})' .github/workflows/ci-branch.yml \
  || { echo "  ✗ ci-branch.yml missing actions/cache" >&2; exit 1; }
# shellcheck disable=SC2088  # literal ~ in YAML, not shell-expanded
grep -q '~/\.cache/grype' .github/workflows/ci-branch.yml \
  || { echo "  ✗ ci-branch.yml cache path isn't ~/.cache/grype" >&2; exit 1; }
grep -q 'FORGE_CACHE_FROM_PREFIX' .github/workflows/ci-branch.yml \
  || { echo "  ✗ ci-branch.yml doesn't set FORGE_CACHE_FROM_PREFIX" >&2; exit 1; }
grep -q 'FORGE_CACHE_PUSH' .github/workflows/ci-branch.yml \
  || { echo "  ✗ ci-branch.yml doesn't set FORGE_CACHE_PUSH" >&2; exit 1; }
pass "ci-branch.yml fully wired"

# -----------------------------------------------------------------------------
# Section 5 — build.yml wires buildx + grype cache on both publish jobs
# -----------------------------------------------------------------------------
say "5. build.yml publish-base + publish-derivatives have buildx + grype cache"
# Both jobs should set up buildx and cache grype DB. Check each pattern appears
# at least twice.
setup_count=$(grep -c 'docker/setup-buildx-action' .github/workflows/build.yml)
cache_count=$(grep -Ec 'actions/cache@(v[0-9]+|[0-9a-f]{40})' .github/workflows/build.yml)
[[ ${setup_count} -ge 2 ]] || { echo "  ✗ build.yml buildx setup appears ${setup_count}× (want ≥2)" >&2; exit 1; }
[[ ${cache_count} -ge 2 ]] || { echo "  ✗ build.yml grype cache appears ${cache_count}× (want ≥2)" >&2; exit 1; }
pass "build.yml covers both publish jobs"

# -----------------------------------------------------------------------------
# Section 6 — ci-nightly.yml has buildx + grype cache
# -----------------------------------------------------------------------------
say "6. ci-nightly.yml has buildx + grype cache"
grep -q 'docker/setup-buildx-action' .github/workflows/ci-nightly.yml \
  || { echo "  ✗ ci-nightly.yml missing buildx setup" >&2; exit 1; }
# shellcheck disable=SC2088  # literal ~ in YAML, not shell-expanded
grep -q '~/\.cache/grype' .github/workflows/ci-nightly.yml \
  || { echo "  ✗ ci-nightly.yml missing grype cache" >&2; exit 1; }
# Nightly doesn't push cache (it's a clean-cache audit).
grep -qE "FORGE_CACHE_PUSH:\s*'0'" .github/workflows/ci-nightly.yml \
  || { echo "  ✗ ci-nightly.yml should set FORGE_CACHE_PUSH=0" >&2; exit 1; }
pass "ci-nightly.yml: buildx + grype cache, no cache push"

# -----------------------------------------------------------------------------
# Section 7 — PR events don't push cache (fork-safe)
# -----------------------------------------------------------------------------
say "7. ci-branch.yml: FORGE_CACHE_PUSH is 0 on PRs, 1 on push"
grep -q "github.event_name == 'push' && '1' || '0'" .github/workflows/ci-branch.yml \
  || { echo "  ✗ ci-branch.yml FORGE_CACHE_PUSH gate not wired to push vs PR" >&2; exit 1; }
pass "PR events cache-pull-only; push-to-dev writes the cache"

# -----------------------------------------------------------------------------
# Section 8 — yamllint clean on all three workflows
# -----------------------------------------------------------------------------
say "8. updated workflows lint clean"
yamllint -d "{extends: default, rules: {line-length: disable, document-start: disable, truthy: {check-keys: false}}}" \
  .github/workflows/ci-branch.yml .github/workflows/build.yml .github/workflows/ci-nightly.yml >/dev/null
pass "yamllint clean"

echo
echo "FG-021+022 acceptance: all sections passed."
