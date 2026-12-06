---
id: FG-100
slug: paperclip-full-git-ops
status: shipped            # draft → ready → in-progress → shipped
owner: bboortz
created: 2026-12-06
---

# FG-100 — paperclip-full-trixie: git + openssh-client for agent git work

For the operator running `paperclip-full-trixie` as an agent control plane
(the homelab `paperclip-hermes` stack): the bundled agent CLIs need to do real
git work — `clone`, `status`, `diff`, `commit`, `push` — against the host git
repos bind-mounted into the container. Today the image ships **no git binary**
(verified: `node:24-trixie-slim` is slim, the pre-builder/base/runtime layers
add only `ca-certificates`, `dumb-init`, `/hc`, and `python3`), so every git
operation fails with `git: not found`. This story adds `git` + `openssh-client`
to the runtime and bakes a system-wide `safe.directory '*'` so git doesn't
refuse the bind-mounted repos over a UID mismatch.

## 9 canonical answers

See `_9-questions.md` for the question set.

1. **Who** — ops / the operator running Paperclip's local-CLI agent adapters
   (`paperclip-full-trixie`). Concretely: the homelab `paperclip-hermes` stack,
   where `/home/mainuser/git` is bind-mounted to `/home/deploy/git` so agents
   read/edit repos.
2. **When** — an agent inside Paperclip performs a git operation against a
   bind-mounted host repo (clone a new repo, stage + commit a change, push a
   branch, inspect `git log`/`git diff`).
3. **What success looks like** — `git` and `ssh` resolve on `PATH` inside the
   runtime; `git --version` / `ssh -V` exit 0; `git config --system
   --get-all safe.directory` returns `*`; and `git status` in a bind-mounted
   repo owned by a **different host UID** than the container's runtime user
   (65532) succeeds instead of failing with `detected dubious ownership`.
4. **Urgency** — quality-of-life / correctness. The live full variant is
   deployed and agents cannot do git work without this; not security-critical.
5. **Happy path** —
   1. Daily cron rebuilds `paperclip-full-trixie`; the runtime apt block now
      installs `python3 git openssh-client` and runs
      `git config --system --add safe.directory '*'`.
   2. Operator pulls the new digest; agents in the container run git commands
      against `/home/deploy/git/<repo>` (host-owned uid 2001, container uid
      65532) with no ownership error and SSH-remote support available.
6. **Edge cases / failure modes** —
   - **Dubious ownership**: host repos owned uid 2001, container runs 65532 →
     git refuses without `safe.directory`. Bypassed system-wide with `'*'`
     (literal asterisk — matches any repo path, for all users, via
     `/etc/gitconfig`).
   - **SSH remotes**: `git clone git@…`/`git push` over SSH need
     `openssh-client` (ssh binary + known_hosts handling); plain HTTPS remotes
     work with git + the already-present CA bundle.
   - **No passwd entry for the nonroot uid**: the `base/node-slim-trixie` chain
     ships no `/etc/passwd` entry for uid 65532, and OpenSSH `ssh` getpwuid()s
     at startup and fatals (`No user exists for uid 65532`) — which would break
     git-over-SSH for the user the image runs as. The image adds a passwd +
     group entry for 65532 (home `/paperclip`).
   - **New CVEs**: git + openssh-client + their deps (perl, libcurl, …) widen
     the dpkg closure; absorbed by the existing `scan.nonzero-accepted`
     baseline (regression gate fires only on NEW CRITICALs).
7. **Out of scope** —
   - `paperclip-slim-trixie` (lean HTTP-adapter core stays git-free; this is
     full-variant only).
   - git identity / credentials / SSH keys — supplied at deploy (env, mounts),
     never baked into the image.
   - git-lfs, git-crypt, or any git extension beyond stock git.
8. **How we know it's done** — see Gherkin below;
   `tests/acceptance/test_FG_100_paperclip-full-git-ops.sh`.
9. **Capabilities delivered or extended** —

   - NEW `image.paperclip-git-ops` — `paperclip-full-trixie` ships `git` +
     `openssh-client` and a system-wide `safe.directory '*'` so the bundled
     agent CLIs can do git work against bind-mounted host repos despite a
     UID mismatch.
   - EXT `image.paperclip-full` — the full variant's runtime surface grows
     the git toolchain (docs + "Covered by" pointer).

## Gherkin acceptance

```
Scenario: git and openssh-client are present in the runtime
  Given a built paperclip-full-trixie image
  When I run `git --version` and `ssh -V` in the container
  Then both exit 0
   And git reports a 2.x version

Scenario: dubious-ownership is bypassed system-wide
  Given a built paperclip-full-trixie image
  When I run `git config --system --get-all safe.directory`
  Then the output contains the literal `*`

Scenario: git operates on a foreign-owned bind-mounted repo
  Given a git repository on the host owned by a UID other than 65532
  When the container (runtime user 65532) runs `git status` in the mounted repo
  Then git does NOT fail with "detected dubious ownership"
   And the command exits 0
```

## References

- Plan: `docs/plan/FG-100-paperclip-full-git-ops-plan.md`
- Red test: `tests/acceptance/test_FG_100_paperclip-full-git-ops.sh`
- Capabilities: see `docs/specs/CAPABILITIES.md` (`image.paperclip-git-ops`)
