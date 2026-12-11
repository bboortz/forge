#!/usr/bin/env bash
#
# Covers: FG-103
# CAPs:   ci.nightly-disk-headroom, ci.nightly-github-api-auth, ci.nightly-diagnosable-builds, test.smoke-server-helper
#
# Validates FG-103: ci-nightly's check-strict job frees the runner's root
# disk before the cold rebuild of every image (paperclip-full-trixie died
# silently / took the runner down on 2026-12-06/07/09/10 at the same
# commit that passed 2026-12-08), reports disk usage after the sweep even
# on failure, tests the dispatched ref on workflow_dispatch (so a fix can
# be proven on a real runner before merge), and every acceptance test that
# builds a paperclip image surfaces the build log tail on failure instead
# of discarding it.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-103]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

WF=.github/workflows/ci-nightly.yml

# Emits "<idx>\t<name>\t<if>\t<run>" per step of jobs.check-strict, plus the
# checkout ref as "REF\t<ref>". Single YAML parse shared by sections 1-3.
STEPS="$(python3 - "${WF}" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
steps = doc["jobs"]["check-strict"]["steps"]
for i, s in enumerate(steps):
    if str(s.get("uses", "")).startswith("actions/checkout"):
        print("REF\t" + str((s.get("with") or {}).get("ref", "")))
    run = (s.get("run") or "").replace("\n", " ").replace("\t", " ")
    print(f"{i}\t{s.get('name', '')}\t{s.get('if', '')}\t{run}")
PY
)"
step_idx() { awk -F'\t' -v n="$1" '$2 == n { print $1; exit }' <<<"${STEPS}"; }
step_field() { awk -F'\t' -v n="$1" -v f="$2" '$2 == n { print $f; exit }' <<<"${STEPS}"; }

# --- (1) disk freed before the sweep ---
say "1. check-strict frees runner disk BEFORE make check-strict"
FREE_I="$(step_idx 'Free runner disk')"
MAKE_I="$(step_idx 'make check-strict')"
[[ -n "${FREE_I}" ]] || fail "no 'Free runner disk' step in ${WF} check-strict"
[[ -n "${MAKE_I}" ]] || fail "no 'make check-strict' step in ${WF} check-strict"
(( FREE_I < MAKE_I )) || fail "'Free runner disk' (step ${FREE_I}) must run before 'make check-strict' (step ${MAKE_I})"
FREE_RUN="$(step_field 'Free runner disk' 4)"
for d in /usr/local/lib/android /usr/share/dotnet /opt/ghc /opt/hostedtoolcache/CodeQL; do
  grep -qF "${d}" <<<"${FREE_RUN}" || fail "'Free runner disk' does not remove ${d}"
done
# actionlint is `go install`ed later in the job — the Go toolcache must survive.
if grep -qE '/opt/hostedtoolcache([[:space:]/]*$|[[:space:]]|/go)' <<<"${FREE_RUN}"; then
  fail "'Free runner disk' must not remove /opt/hostedtoolcache wholesale or its go/ dir (actionlint needs Go)"
fi
grep -q 'df -h' <<<"${FREE_RUN}" || fail "'Free runner disk' must log df -h (before/after headroom)"
pass "disk freed (android/dotnet/ghc/CodeQL) before the sweep; Go toolcache kept; df logged"

# --- (2) post-sweep disk report, even on failure ---
say "2. disk usage reported after check-strict, if: always()"
REP_I="$(step_idx 'Disk usage after check-strict')"
[[ -n "${REP_I}" ]] || fail "no 'Disk usage after check-strict' step"
(( REP_I > MAKE_I )) || fail "disk report must run after 'make check-strict'"
[[ "$(step_field 'Disk usage after check-strict' 3)" == "always()" ]] \
  || fail "disk report must be 'if: always()' (a failed sweep is exactly when we need it)"
grep -q 'df -h' <<<"$(step_field 'Disk usage after check-strict' 4)" || fail "disk report must run df -h"
pass "post-sweep df + docker system df on always()"

# --- (3) dispatch tests the dispatched ref; schedule stays on dev ---
say "3. checkout ref: schedule → dev, workflow_dispatch → dispatched ref"
REF="$(awk -F'\t' '$1 == "REF" { print $2; exit }' <<<"${STEPS}")"
[[ "${REF}" != "dev" ]] || fail "checkout ref is hard-coded to dev — a dispatched run on a fix branch would test dev, not the fix"
grep -qF "github.event_name == 'schedule'" <<<"${REF}" || fail "checkout ref must pin dev for schedule events (got: ${REF})"
grep -qF "'dev'" <<<"${REF}" || fail "checkout ref must still resolve to dev on schedule (got: ${REF})"
grep -qF "github.ref" <<<"${REF}" || fail "checkout ref must fall back to github.ref on dispatch (got: ${REF})"
pass "ref = ${REF}"

# --- (4) paperclip acceptance builds surface their log on failure ---
say "4. no acceptance test discards a paperclip build's output"
BAD="$(grep -nE 'build-image\.sh paperclip-[a-z-]+ .*>/dev/null' tests/acceptance/*.sh || true)"
[[ -z "${BAD}" ]] || fail "paperclip build output discarded (failure would be undiagnosable):"$'\n'"${BAD}"
mapfile -t BUILDERS < <(grep -lE 'build-image\.sh paperclip-' tests/acceptance/*.sh)
(( ${#BUILDERS[@]} >= 5 )) || fail "expected ≥5 paperclip-building acceptance tests, found ${#BUILDERS[@]}"
for t in "${BUILDERS[@]}"; do
  # shellcheck disable=SC2016  # literal source text, not an expansion
  grep -qF 'tail -n 40 "${BUILD_LOG}" >&2' "${t}" || fail "${t}: build failure must print the log tail to stderr"
done
pass "${#BUILDERS[@]} paperclip-building tests print the last 40 build-log lines on failure"

# --- (5) log-tail pattern behaves: failing build → tail on stderr, rc≠0 ---
say "5. log-tail pattern prints the real error on a failing build"
TMP="$(mktemp -d)"; trap 'rm -rf "${TMP}"' EXIT
cat > "${TMP}/fakebuild.sh" <<'SH'
#!/usr/bin/env bash
for i in $(seq 1 100); do echo "step ${i}"; done
echo "ERROR: failed to solve: no space left on device"
exit 1
SH
set +e
ERR="$( { BUILD_LOG="$(mktemp -p "${TMP}")"
  bash "${TMP}/fakebuild.sh" >"${BUILD_LOG}" 2>&1 \
    || { tail -n 40 "${BUILD_LOG}" >&2; exit 7; }
} 2>&1 >/dev/null )"
RC=$?
set -e
[[ ${RC} -eq 7 ]] || fail "pattern must propagate build failure (rc ${RC})"
grep -q 'no space left on device' <<<"${ERR}" || fail "root-cause line not surfaced on stderr"
grep -q 'step 1$' <<<"${ERR}" && fail "tail must be bounded (printed the whole log)"
pass "failing build → last 40 lines (incl. root cause) on stderr, rc propagated"

# --- (6) no http_code ready probe treats curl's connection-refused 000 as ready ---
say "6. every http_code-based --ready probe rejects curl's 000 (connection refused)"
mapfile -t PROBES < <(grep -lE -- '--ready .*http_code' images/*/tests/*.sh images/*/*/tests/*.sh 2>/dev/null || true)
(( ${#PROBES[@]} >= 1 )) || fail "expected ≥1 http_code ready probe (nginx-scratch-alpine)"
for f in "${PROBES[@]}"; do
  RE="$(grep -E -- '--ready .*http_code' "${f}" | grep -oE "grep -qE '[^']+'" | head -1 | sed -E "s/^grep -qE '//; s/'\$//")"
  [[ -n "${RE}" ]] || fail "${f}: cannot extract the ready probe's grep -qE pattern"
  if grep -qE "${RE}" <<<"000"; then fail "${f}: ready pattern '${RE}' accepts 000 → probe races the server"; fi
  grep -qE "${RE}" <<<"404" || fail "${f}: ready pattern '${RE}' rejects a real 404"
done
pass "${#PROBES[@]} http_code ready probe(s): 000 rejected, real status accepted"

# --- (7) smoke-server names a failing test command ---
say "7. scripts/smoke-server.sh reports which test command failed"
# shellcheck disable=SC2016  # literal source text, not an expansion
grep -qF 'echo "test failed (rc ${rc}): ${TEST_CMD}" >&2' scripts/smoke-server.sh \
  || fail "smoke-server.sh must print the failing test command + rc to stderr"
if grep -qE '^[[:space:]]*bash -c "\$\{TEST_CMD\}"[[:space:]]*$' scripts/smoke-server.sh; then
  fail "smoke-server.sh still runs TEST_CMD bare (set -e exits before reporting)"
fi
pass "failing test command + rc reported"

# --- (8) nightly authenticates GitHub API release resolves like ci-branch/build ---
say "8. make check-strict gets GITHUB_TOKEN (api.github.com latest-release resolves)"
TOK="$(python3 - "${WF}" <<'PY2'
import sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["jobs"]["check-strict"]["steps"]
s = next(s for s in steps if s.get("name") == "make check-strict")
print((s.get("env") or {}).get("GITHUB_TOKEN", ""))
PY2
)"
# shellcheck disable=SC2016  # literal GHA expression
[[ "${TOK}" == '${{ secrets.GITHUB_TOKEN }}' ]] \
  || fail "'make check-strict' must set env GITHUB_TOKEN: \${{ secrets.GITHUB_TOKEN }} (got: '${TOK}') — unauthenticated api.github.com resolves rate-limit on shared runners"
API_IMGS="$(grep -l 'api.github.com' images/*/Dockerfile images/*/*/Dockerfile 2>/dev/null | wc -l)"
pass "token passed; ${API_IMGS} image(s) resolve releases via api.github.com"

# --- (9) build-image.sh surfaces the build-log tail on every failure exit ---
say "9. scripts/build-image.sh prints the build-log tail on failure"
grep -qE '^_fail_tail\(\) \{' scripts/build-image.sh || fail "build-image.sh lacks _fail_tail()"
# shellcheck disable=SC2016  # literal source text
grep -qF 'tail -n 40 "${_build_log}" >&2' scripts/build-image.sh || fail "_fail_tail must tail the build log to stderr"
N_EXIT="$(grep -cE '^[[:space:]]*exit "\$\{_rc\}"' scripts/build-image.sh)"
N_TAIL="$(grep -B2 -E '^[[:space:]]*exit "\$\{_rc\}"' scripts/build-image.sh | grep -c '_fail_tail')"
(( N_EXIT >= 2 )) || fail "expected ≥2 failing-build exits in build-image.sh, found ${N_EXIT}"
[[ "${N_TAIL}" -eq "${N_EXIT}" ]] || fail "${N_TAIL}/${N_EXIT} failing-build exits call _fail_tail first"
pass "all ${N_EXIT} failing-build exits print the last 40 log lines to stderr"

# --- (10) CAPs + traceability ---
say "10. CAPs registered + traceability green"
for c in ci.nightly-disk-headroom ci.nightly-github-api-auth ci.nightly-diagnosable-builds; do
  grep -qE "^### ${c}\$" docs/specs/CAPABILITIES.md || fail "CAP ${c} not in CAPABILITIES.md"
done
test -f docs/stories/FG-103-nightly-runner-disk.md || fail "story missing"
test -f docs/plan/FG-103-nightly-runner-disk-plan.md || fail "plan missing"
grep -q 'FG-103' docs/stories/INDEX.md || fail "INDEX missing FG-103"
bash scripts/verify-traceability.sh >/dev/null || fail "verify-traceability red"
pass "CAPs + story + plan + INDEX present; traceability green"

printf '\nFG-103 acceptance: all sections passed.\n'
