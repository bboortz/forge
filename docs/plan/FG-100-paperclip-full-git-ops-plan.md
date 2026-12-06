# FG-100 — Plan: paperclip-full-trixie git + openssh-client for agent git work

**Story**: [`docs/stories/FG-100-paperclip-full-git-ops.md`](../stories/FG-100-paperclip-full-git-ops.md)
**Status**: in-progress
**Branch**: `feat/FG-100-paperclip-full-git-ops`

## Design delta

The `paperclip-full-trixie` runtime apt block currently installs only
`python3` on top of `base/node-slim-trixie`. FG-100 extends that single
`RUN` to `python3 git openssh-client` and appends
`git config --system --add safe.directory '*'` to the same layer (still
`USER 0`, so `/etc/gitconfig` is created root-owned and readable by the
nonroot runtime user 65532).

- **git** — the agent CLIs bundled in the full variant shell out to `git` for
  clone/status/diff/commit/push. Without it they fail with `git: not found`.
- **openssh-client** — SSH-remote support (`git clone git@…`, `git push` to an
  SSH remote) plus `known_hosts` handling. HTTPS remotes already work via the
  base image's CA bundle; SSH does not without the ssh binary.
- **`safe.directory '*'`** — the host repos under `/home/deploy/git` are owned
  by uid 2001 (`mainuser`) while the container runs as 65532. git ≥ 2.35.2
  refuses a repo whose worktree is owned by a different user with
  `fatal: detected dubious ownership in repository`. The literal `*` value
  whitelists every path for every user, system-wide — the minimal config that
  makes git usable against arbitrary bind-mounted host repos.

Scope is `paperclip-full-trixie` only. `paperclip-slim-trixie` stays the lean
HTTP-adapter core and remains git-free.

## Alternatives rejected

- **Install git in `base/node-slim-trixie`** — would push git onto every Node
  consumer (uptime-kuma, prometheus UI-builder stages, slim Paperclip) that
  neither needs nor wants it. The need is specific to the full agent-CLI
  variant; keep it there.
- **Per-repo `safe.directory` entries** — the set of bind-mounted repos is
  operator-defined and open-ended; enumerating them in the image is impossible.
  `'*'` is the only value that generalizes.
- **Run the container as uid 2001 to match the host** — fights the image's
  baked nonroot 65532 contract and would differ per host (server2's mainuser is
  2001, not a fixed value). `safe.directory` is UID-agnostic and portable.
- **Chown the host repos to 65532** — invasive on the host, breaks the shell
  user's own ownership, and doesn't survive new repos. Rejected.

## Breaking changes

None. No change to the verify command, the pull reference
(`ghcr.io/bboortz/paperclip-full-trixie:latest`), tag naming, or attestation
format. Purely additive runtime surface. The dpkg closure (and therefore the
SBOM + scan) grows; absorbed by the existing `scan.nonzero-accepted` baseline.

## Merge plan

Full `make check` matrix (`memory/workflow.md § Blocking gates`). No waivers.
Image-touching, so CI also runs `make build && make scan && make verify` for
`paperclip-full-trixie`. The acceptance test's heavy build+smoke+functional
section is gated behind `FG100_SKIP_BUILD=1` for fast local structural runs;
CI runs it unset. `scan-baseline.json` may need a refresh if git/openssh pull
in a new CRITICAL — handled in CI against the freshly built digest.

## Rollout plan

Default path: `dev` → `main` (CI fast-forward) → next 03:00 UTC cron rebuilds
and publishes `paperclip-full-trixie:latest`. The homelab picks up the new
digest on its next pull; no homelab compose change required (the bind mount and
run-as-65532 posture are unchanged — this only makes git work inside them).

## Shipping evidence

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: git and openssh-client are present | `tests/acceptance/test_FG_100_paperclip-full-git-ops.sh` (§4) + `images/paperclip-full-trixie/tests/smoke_git_openssh.sh` | ⚠️ |
| Scenario: dubious-ownership bypassed system-wide | `tests/acceptance/test_FG_100_paperclip-full-git-ops.sh` (§2,§4) + `smoke_git_openssh.sh` | ⚠️ |
| Scenario: git operates on foreign-owned bind-mounted repo | `tests/acceptance/test_FG_100_paperclip-full-git-ops.sh` (§5) | ⚠️ |
| CAP `image.paperclip-git-ops` | `tests/acceptance/test_FG_100_paperclip-full-git-ops.sh` + `docs/specs/CAPABILITIES.md#imagepaperclip-git-ops` + `images/paperclip-full-trixie/PROMISES.yaml` | ⚠️ |
| CAP `image.paperclip-full` (EXT) | `images/paperclip-full-trixie/PROMISES.yaml` + `docs/specs/CAPABILITIES.md#imagepaperclip-full` | ⚠️ |
