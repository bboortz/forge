#!/usr/bin/env bash
#
# Covers: FG-108
# CAPs:   arch.verify-no-pipe-to-shell, tooling.make-tools-ci-parity
#
# Validates FG-108: nothing in the repo downloads a script and feeds it
# straight to a shell. The orphaned scripts/install-anchore-tool.sh is gone,
# `make tools` installs syft/grype/cosign from the same images CI uses, and
# scripts/verify-no-pipe-to-shell.py (wired into test-fast) stops the pattern
# from coming back.
# Offline: docker and curl are stubbed; the gate runs in throwaway git repos.

set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

say()  { printf '\n\033[1;36m[FG-108]\033[0m %s\n' "$*"; }
pass() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

ROOT=$PWD
GATE="${ROOT}/scripts/verify-no-pipe-to-shell.py"
TMP=$(mktemp -d)
trap 'rm -rf "${TMP}"' EXIT

# -----------------------------------------------------------------------------
say "1. the orphaned installer is gone and nothing refers to it"
[[ ! -e scripts/install-anchore-tool.sh ]] || fail "scripts/install-anchore-tool.sh is back"
if hits=$(git grep -l 'install-anchore-tool' -- Makefile .github scripts images); then
  fail "live references to install-anchore-tool: ${hits}"
fi
pass "no script, no callers"

# -----------------------------------------------------------------------------
say "2. the gate passes on this repo"
[[ -x "${GATE}" ]] || fail "scripts/verify-no-pipe-to-shell.py missing or not executable"
out=$("${GATE}" 2>&1) || fail "gate is red on HEAD: ${out}"
pass "${out}"

# -----------------------------------------------------------------------------
# Sentinels are assembled from ${F}/${W} so this file doesn't trip the gate.
F=curl
W=wget
REPO="${TMP}/repo"
git init -q "${REPO}"

# run_gate <filename> <content>: scan a repo holding just that file.
run_gate() {
  printf '%s\n' "$2" > "${REPO}/$1"
  set +e
  out=$(cd "${REPO}" && "${GATE}" 2>&1)
  rc=$?
  set -e
  rm -f "${REPO:?}/$1"
}

say "3. the gate fires on every remote-script-to-shell shape"
expect_red() {
  run_gate "$2" "$3"
  [[ ${rc} -eq 1 ]] || fail "$1: expected exit 1, got ${rc}: ${out}"
  grep -qF "$2:" <<<"${out}" || fail "$1: output doesn't name $2: ${out}"
  pass "$1"
}
expect_red "pipe to sh"             Makefile   "	${F} -sSfL https://x.test/i.sh | sh -s -- -b /bin"
expect_red "pipe to sudo bash"      a.sh       "${F} -fsSL https://x.test/i.sh | sudo -E bash -"
expect_red "pipe to /bin/sh"        a.sh       "${W} -qO- https://x.test/i.sh | /bin/sh"
expect_red "through a middle pipe"  a.sh       "${F} https://x.test/i.sh | tee i.sh | bash"
expect_red "backslash continuation" Dockerfile "RUN ${F} -sSfL https://x.test/i.sh \\
      | sh -s -- -b /usr/local/bin"
expect_red "trailing-pipe newline"  ci.yml     "        ${F} -sSfL https://x.test/i.sh |
          bash"
expect_red "comment inside a RUN"   Dockerfile "RUN ${F} -sSfL https://x.test/i.sh \\
# explain
      | sh"
expect_red "sh -c substitution"     a.sh       "sh -c \"\$(${F} -fsSL https://x.test/i.sh)\""
expect_red "eval substitution"      a.sh       "eval \"\$(${F} -fsSL https://x.test/i.sh)\""
expect_red "process substitution"   a.sh       "bash <(${F} -fsSL https://x.test/i.sh)"

run_gate a.sh "true
${F} https://x.test/i.sh | sh"
grep -qF 'a.sh:2:' <<<"${out}" || fail "gate doesn't report the line number: ${out}"
pass "reports file:line"

say "4. the gate stays quiet on legitimate downloads"
expect_green() {
  run_gate "$2" "$3"
  [[ ${rc} -eq 0 ]] || fail "$1: expected exit 0, got ${rc}: ${out}"
  pass "$1"
}
expect_green "pipe to jq / tar"        a.sh     "${F} -fsSL https://x.test/a.json | jq . ; ${F} https://x.test/a.tgz | tar xz"
expect_green "pipe to sha256sum/shasum" a.sh    "${F} -fsSL https://x.test/a | shasum -a 256"
expect_green "separate command piped"  a.sh     "${F} -o f https://x.test/a && echo true | sh"
expect_green "status-code capture"     a.sh     "bash -c \"code=\$(${F} -s https://x.test/)\""
expect_green "comment"                 a.sh     "# never ${F} https://x.test/i.sh | sh"
expect_green "prose in Markdown"       notes.md "${F} https://x.test/i.sh | sh"

# -----------------------------------------------------------------------------
say "5. the gate is wired into test-fast"
grep -qE '^test-fast:.*verify-no-pipe-to-shell' Makefile \
  || fail "test-fast doesn't depend on verify-no-pipe-to-shell"
grep -qF 'scripts/verify-no-pipe-to-shell.py' <<<"$(make -n verify-no-pipe-to-shell)" \
  || fail "make verify-no-pipe-to-shell doesn't run the script"
pass "test-fast → verify-no-pipe-to-shell"

# -----------------------------------------------------------------------------
say "6. make tools installs the same images as CI, and never calls curl"
BIN="${TMP}/bin"
mkdir -p "${BIN}" "${TMP}/home"
# A closed PATH, so a syft/grype/cosign on the host can't hide the install.
for t in bash sh make awk mkdir chmod cat dirname basename seq sleep env; do
  ln -s "$(command -v "${t}")" "${BIN}/${t}"
done
cat > "${BIN}/docker" <<STUB
#!/usr/bin/env bash
echo "\$*" >> "${TMP}/docker.log"
case "\$1" in
  create) echo cid-stub ;;
  cp)     echo stub > "\$3" ;;
esac
STUB
for t in curl wget; do
  printf '#!/usr/bin/env bash\necho "%s $*" >> "%s"\nexit 1\n' "${t}" "${TMP}/net.log" > "${BIN}/${t}"
done
printf '#!/usr/bin/env bash\n' > "${BIN}/pre-commit"
chmod +x "${BIN}"/{docker,curl,wget,pre-commit}

out=$(env -i HOME="${TMP}/home" PATH="${BIN}" make tools 2>&1) || fail "make tools failed: ${out}"
[[ ! -e "${TMP}/net.log" ]] || fail "make tools used a direct download: $(cat "${TMP}/net.log")"
for t in syft grype cosign; do
  [[ -x "${TMP}/home/.local/bin/${t}" ]] || fail "make tools didn't install ${t}: ${out}"
  img=$(grep -E "^pull .*/${t}:" "${TMP}/docker.log" | awk '{print $NF}')
  [[ -n "${img}" ]] || fail "make tools never pulled a ${t} image"
  grep -qF "install-tool-from-docker.sh ${img} " .github/workflows/build.yml \
    || fail "make tools pulls ${img}, but build.yml installs a different ${t} image"
  pass "${t} ← ${img} (same as build.yml)"
done

: > "${TMP}/docker.log"
printf '#!/usr/bin/env bash\n' | tee "${BIN}/syft" "${BIN}/grype" > "${BIN}/cosign"
chmod +x "${BIN}"/{syft,grype,cosign}
env -i HOME="${TMP}/home" PATH="${BIN}" make tools >/dev/null 2>&1 || fail "make tools failed with tools present"
[[ ! -s "${TMP}/docker.log" ]] || fail "make tools re-installed tools already on PATH"
pass "tools already on PATH are left alone"

echo
echo "FG-108 acceptance: all sections passed."
