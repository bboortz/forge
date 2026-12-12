#!/usr/bin/env bash
#
# Covers: FG-100
# CAPs:   image.paperclip-git-ops, image.paperclip-full
#
# paperclip-full-trixie gains git + openssh-client + a system-wide
# safe.directory='*' so the bundled agent CLIs can do git work against
# bind-mounted host repos owned by a different UID than the runtime user.
#
# Structural sections (1-3) always run. The heavy build + smoke + functional
# foreign-ownership section (4-5) is skippable via FG100_SKIP_BUILD=1.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-100]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

D=images/paperclip-full-trixie
IMG=forge-local/paperclip-full-trixie:latest

# --- (1) Dockerfile installs git + openssh-client + bakes safe.directory ---
say "1. runtime apt block adds git + openssh-client; safe.directory baked"
grep -qE 'install[^;]*\bgit\b' "${D}/Dockerfile" \
  || fail "Dockerfile runtime apt block must install git"
grep -qE 'install[^;]*\bopenssh-client\b' "${D}/Dockerfile" \
  || fail "Dockerfile runtime apt block must install openssh-client"
grep -qE "git config --system --add safe\.directory '\*'" "${D}/Dockerfile" \
  || fail "Dockerfile must run: git config --system --add safe.directory '*'"
pass "git + openssh-client installed; safe.directory '*' baked"

# --- (2) per-image smoke exists ---
say "2. smoke_git_openssh.sh present + executable"
test -x "${D}/tests/smoke_git_openssh.sh" \
  || fail "${D}/tests/smoke_git_openssh.sh missing or not executable"
pass "smoke present"

# --- (3) CAP documented + traceability + PROMISES coverage ---
say "3. CAP registered + traceability green + PROMISES references the CAP"
grep -q "^### image.paperclip-git-ops\$" docs/specs/CAPABILITIES.md \
  || fail "CAPABILITIES missing ### image.paperclip-git-ops"
grep -q 'image.paperclip-git-ops' "${D}/PROMISES.yaml" \
  || fail "PROMISES.yaml must reference image.paperclip-git-ops via caps:"
bash scripts/verify-traceability.sh >/dev/null || fail "traceability check failed"
pass "CAP registered + traceability green + PROMISES coverage present"

# --- heavy: build + smokes + functional foreign-ownership. Skip w/ env. ---
if [[ "${FG100_SKIP_BUILD:-0}" == "1" ]]; then
  echo; echo "FG-100: structural sections passed (build/smoke/functional skipped)."; exit 0
fi

# --- (4) builds + git/ssh present + safe.directory set in-container ---
say "4. paperclip-full-trixie builds + git/ssh present + safe.directory='*'"
BUILD_LOG="$(mktemp)"
bash scripts/build-image.sh paperclip-full-trixie >"${BUILD_LOG}" 2>&1 \
  || { tail -n 40 "${BUILD_LOG}" >&2; fail "build failed"; }
rm -f "${BUILD_LOG}"
for s in "${D}"/tests/smoke_*.sh; do
  [[ -f "$s" ]] || continue
  bash "$s" >/dev/null || fail "smoke failed: ${s}"
done
pass "built + all smokes green (git, ssh, safe.directory)"

# --- (5) functional: git status on a foreign-owned bind-mounted repo ---
say "5. git status succeeds on a host repo owned by a non-65532 UID"
TMPREPO="$(mktemp -d)"
cleanup5(){ rm -rf "${TMPREPO}" 2>/dev/null || true; }
trap cleanup5 EXIT
git -C "${TMPREPO}" init -q
git -C "${TMPREPO}" config user.email fg100@forge.local
git -C "${TMPREPO}" config user.name fg100
echo hi > "${TMPREPO}/f"
git -C "${TMPREPO}" add f
git -C "${TMPREPO}" commit -qm seed
# Match the homelab bind-mount posture: the host git dir is world-traversable
# (the homelab mounts it mode 0777) so the container's nonroot uid can enter
# it. `mktemp -d` is 0700, which blocks uid 65532 with EACCES *before* git
# evaluates ownership — chmod so §5 exercises safe.directory, not dir perms.
chmod -R a+rwX "${TMPREPO}"
HOST_UID="$(stat -c '%u' "${TMPREPO}")"
if [[ "${HOST_UID}" == "65532" ]]; then
  pass "host repo already owned by 65532 — ownership-mismatch path not exercisable here (config asserted in §4)"
else
  set +e
  out="$(docker run --rm -u 65532 -v "${TMPREPO}:/repo" --entrypoint git "${IMG}" -C /repo status 2>&1)"
  rc=$?
  set -e
  if [[ $rc -ne 0 ]]; then
    echo "${out}" >&2
    fail "git status failed (rc=${rc}) on foreign-owned repo (uid ${HOST_UID} vs container 65532)"
  fi
  case "${out}" in
    *"dubious ownership"*) fail "git still reports dubious ownership — safe.directory not effective" ;;
  esac
  pass "git status exit 0 on repo owned by uid ${HOST_UID} (container uid 65532), no dubious-ownership error"
fi

echo
echo "FG-100 acceptance: all sections passed."
