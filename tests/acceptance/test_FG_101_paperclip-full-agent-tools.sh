#!/usr/bin/env bash
#
# Covers: FG-101
# CAPs:   image.paperclip-agent-tools, image.paperclip-full
#
# paperclip-full-trixie completes its agent CLI toolset — git / curl / gh /
# ssh / rsync / jq. FG-100 delivered git + ssh; FG-101 adds curl, gh, rsync,
# jq. curl/rsync/jq come from the Debian archive in the runtime apt block; gh
# is downloaded + SHA256-verified in the builder stage and COPY'd in (no
# third-party apt repo).
#
# Structural sections (1-3) always run. The heavy build + smoke + PATH section
# (4) is skippable via FG101_SKIP_BUILD=1.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-101]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

D=images/paperclip-full-trixie
IMG=forge-local/paperclip-full-trixie:latest

# --- (1) Dockerfile: curl/rsync/jq via apt; gh via verified builder download -
say "1. runtime apt adds curl/rsync/jq; gh is downloaded + SHA256-verified in builder; no 3rd-party apt"
# curl / rsync / jq installed in a runtime apt block.
for pkg in curl rsync jq; do
  grep -qE "install[^;]*\\b${pkg}\\b" "${D}/Dockerfile" \
    || fail "Dockerfile runtime apt block must install ${pkg}"
done
pass "curl + rsync + jq in an apt install line"

# gh resolved/downloaded + SHA-verified in the builder, then COPY'd into runtime.
grep -qE 'releases/(latest|download)' "${D}/Dockerfile" \
  || fail "Dockerfile must resolve/download gh from a GitHub release"
grep -qE 'cli/cli' "${D}/Dockerfile" \
  || fail "Dockerfile must reference the cli/cli (gh) repo"
grep -qE 'sha256sum -c' "${D}/Dockerfile" \
  || fail "Dockerfile must SHA256-verify the gh tarball (sha256sum -c)"
grep -qE 'COPY --from=builder[[:space:]]+/usr/local/bin/gh[[:space:]]+/usr/local/bin/gh' "${D}/Dockerfile" \
  || fail "Dockerfile must COPY gh from the builder stage into the runtime"
pass "gh downloaded from cli/cli release + sha256sum -c + COPY'd from builder"

# No GitHub third-party apt repo / signing key may be added anywhere.
if grep -qiE 'cli\.github\.com|githubcli-archive' "${D}/Dockerfile"; then
  fail "Dockerfile must NOT add GitHub's third-party apt repo/key (cli.github.com)"
fi
pass "no third-party GitHub apt source/key in the Dockerfile"

# --- (2) per-image smoke exists ---
say "2. smoke_agent_tools.sh present + executable"
test -x "${D}/tests/smoke_agent_tools.sh" \
  || fail "${D}/tests/smoke_agent_tools.sh missing or not executable"
pass "smoke present"

# --- (3) CAP documented + traceability + PROMISES coverage ---
say "3. CAP registered + traceability green + PROMISES references the CAP"
grep -q "^### image.paperclip-agent-tools\$" docs/specs/CAPABILITIES.md \
  || fail "CAPABILITIES missing ### image.paperclip-agent-tools"
grep -q 'image.paperclip-agent-tools' "${D}/PROMISES.yaml" \
  || fail "PROMISES.yaml must reference image.paperclip-agent-tools via caps:"
bash scripts/verify-traceability.sh >/dev/null || fail "traceability check failed"
pass "CAP registered + traceability green + PROMISES coverage present"

# --- heavy: build + smokes + full-toolset PATH resolution. Skip w/ env. ---
if [[ "${FG101_SKIP_BUILD:-0}" == "1" ]]; then
  echo; echo "FG-101: structural sections passed (build/smoke/PATH skipped)."; exit 0
fi

# --- (4) builds + all smokes green + git/curl/gh/ssh/rsync/jq all on PATH ---
say "4. paperclip-full-trixie builds + all smokes green + full toolset resolves"
BUILD_LOG="$(mktemp)"
bash scripts/build-image.sh paperclip-full-trixie >"${BUILD_LOG}" 2>&1 \
  || { tail -n 40 "${BUILD_LOG}" >&2; fail "build failed"; }
rm -f "${BUILD_LOG}"
for s in "${D}"/tests/smoke_*.sh; do
  [[ -f "$s" ]] || continue
  bash "$s" >/dev/null || fail "smoke failed: ${s}"
done
pass "built + all smokes green"

say "   full git/curl/gh/ssh/rsync/jq toolset resolves on PATH"
for tool in git curl gh ssh rsync jq; do
  set +e
  out="$(docker run --rm --entrypoint sh "${IMG}" -c "command -v ${tool}" 2>&1)"
  rc=$?
  set -e
  [[ $rc -eq 0 && -n "${out}" ]] || fail "${tool} not resolvable on PATH (rc=${rc}): ${out}"
  pass "${tool} → ${out}"
done

echo
echo "FG-101 acceptance: all sections passed."
