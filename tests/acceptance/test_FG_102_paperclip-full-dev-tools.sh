#!/usr/bin/env bash
#
# Covers: FG-102
# CAPs:   image.paperclip-dev-tools, image.paperclip-full
#
# paperclip-full-trixie gains the build/scan half of its agent toolchain —
# make / gitleaks / zig. make comes from the Debian archive in the runtime apt
# block; gitleaks is downloaded + SHA256-verified in the builder stage and
# COPY'd in (no third-party apt repo); zig is COPY'd from the forge
# builder/zig-trixie image (no second ziglang.org pin). Complements FG-100
# (git/ssh) + FG-101 (curl/gh/rsync/jq).
#
# Structural sections (1-3) always run. The heavy build + smoke + PATH section
# (4) is skippable via FG102_SKIP_BUILD=1.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-102]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

D=images/paperclip-full-trixie
IMG=forge-local/paperclip-full-trixie:latest

# --- (1) Dockerfile: make via apt; gitleaks via verified builder download;
#         zig via COPY-from forge builder image --------------------------------
say "1. runtime apt adds make; gitleaks downloaded + SHA256-verified in builder; zig COPY'd from builder/zig-trixie"

# make installed in a runtime apt block (alongside the FG-100/101 toolchain).
grep -qE "install[^;]*\\bmake\\b" "${D}/Dockerfile" \
  || fail "Dockerfile runtime apt block must install make"
pass "make in an apt install line"

# gitleaks resolved/downloaded + SHA-verified in the builder, then COPY'd in.
grep -qE 'gitleaks/gitleaks' "${D}/Dockerfile" \
  || fail "Dockerfile must reference the gitleaks/gitleaks repo"
grep -qE 'releases/(latest|download)' "${D}/Dockerfile" \
  || fail "Dockerfile must resolve/download a GitHub release"
grep -qE 'gitleaks_checksums\.txt|gitleaks_\$\{GL_VER\}_checksums\.txt|_checksums\.txt' "${D}/Dockerfile" \
  || fail "Dockerfile must fetch the gitleaks release checksums.txt"
grep -qE 'sha256sum -c' "${D}/Dockerfile" \
  || fail "Dockerfile must SHA256-verify the gitleaks tarball (sha256sum -c)"
grep -qE 'COPY --from=builder[[:space:]]+/usr/local/bin/gitleaks[[:space:]]+/usr/local/bin/gitleaks' "${D}/Dockerfile" \
  || fail "Dockerfile must COPY gitleaks from the builder stage into the runtime"
pass "gitleaks downloaded from gitleaks/gitleaks release + sha256sum -c + COPY'd from builder"

# zig COPY'd from the forge builder/zig-trixie image (not re-downloaded here).
grep -qE 'BUILDER_ZIG_REF=ghcr\.io/bboortz/builder/zig-trixie' "${D}/Dockerfile" \
  || fail "Dockerfile must declare ARG BUILDER_ZIG_REF=ghcr.io/bboortz/builder/zig-trixie:..."
grep -qE 'FROM \$\{BUILDER_ZIG_REF\} AS zig-toolchain' "${D}/Dockerfile" \
  || fail "Dockerfile must add a zig-toolchain stage FROM \${BUILDER_ZIG_REF}"
grep -qE 'COPY --from=zig-toolchain[[:space:]]+/usr/local/zig[[:space:]]+/usr/local/zig' "${D}/Dockerfile" \
  || fail "Dockerfile must COPY /usr/local/zig from the zig-toolchain stage"
if grep -qiE 'ziglang\.org' "${D}/Dockerfile"; then
  fail "Dockerfile must NOT fetch zig from ziglang.org (reuse builder/zig-trixie instead)"
fi
pass "zig COPY'd from builder/zig-trixie forge image; no ziglang.org fetch"

# No third-party apt repo / signing key may be added anywhere.
if grep -qiE 'cli\.github\.com|githubcli-archive|gitleaks.*\.list|apt-add-repository' "${D}/Dockerfile"; then
  fail "Dockerfile must NOT add a third-party apt repo/key"
fi
pass "no third-party apt source/key in the Dockerfile"

# --- (2) per-image smoke exists ---
say "2. smoke_dev_tools.sh present + executable"
test -x "${D}/tests/smoke_dev_tools.sh" \
  || fail "${D}/tests/smoke_dev_tools.sh missing or not executable"
pass "smoke present"

# --- (3) CAP documented + traceability + PROMISES coverage ---
say "3. CAP registered + traceability green + PROMISES references the CAP"
grep -q "^### image.paperclip-dev-tools\$" docs/specs/CAPABILITIES.md \
  || fail "CAPABILITIES missing ### image.paperclip-dev-tools"
grep -q 'image.paperclip-dev-tools' "${D}/PROMISES.yaml" \
  || fail "PROMISES.yaml must reference image.paperclip-dev-tools via caps:"
bash scripts/verify-traceability.sh >/dev/null || fail "traceability check failed"
pass "CAP registered + traceability green + PROMISES coverage present"

# --- heavy: build + smokes + build/scan toolset PATH resolution. Skip w/ env. ---
if [[ "${FG102_SKIP_BUILD:-0}" == "1" ]]; then
  echo; echo "FG-102: structural sections passed (build/smoke/PATH skipped)."; exit 0
fi

# --- (4) builds + all smokes green + make/gitleaks/zig all on PATH ---
say "4. paperclip-full-trixie builds + all smokes green + build/scan toolset resolves"
BUILD_LOG="$(mktemp)"
bash scripts/build-image.sh paperclip-full-trixie >"${BUILD_LOG}" 2>&1 \
  || { tail -n 40 "${BUILD_LOG}" >&2; fail "build failed"; }
rm -f "${BUILD_LOG}"
for s in "${D}"/tests/smoke_*.sh; do
  [[ -f "$s" ]] || continue
  bash "$s" >/dev/null || fail "smoke failed: ${s}"
done
pass "built + all smokes green"

say "   make/gitleaks/zig toolset resolves on PATH"
for tool in make gitleaks zig; do
  set +e
  out="$(docker run --rm --entrypoint sh "${IMG}" -c "command -v ${tool}" 2>&1)"
  rc=$?
  set -e
  [[ $rc -eq 0 && -n "${out}" ]] || fail "${tool} not resolvable on PATH (rc=${rc}): ${out}"
  pass "${tool} → ${out}"
done

echo
echo "FG-102 acceptance: all sections passed."
