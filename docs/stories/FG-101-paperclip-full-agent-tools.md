---
id: FG-101
slug: paperclip-full-agent-tools
status: in-progress        # draft → ready → in-progress → shipped
owner: bboortz
created: 2026-12-06
---

# FG-101 — paperclip-full-trixie: complete the agent CLI toolchain (curl, gh, rsync, jq)

For the operator running `paperclip-full-trixie` as an agent control plane
(the homelab `paperclip-hermes` stack): the bundled agent CLIs need a small,
predictable set of command-line tools on `PATH` to do real work — drive
GitHub, make HTTP calls, move files between the bind-mounted host repos, and
parse JSON. The target toolset is **git / curl / gh / ssh / rsync / jq**.
FG-100 already delivered **`git`** + **`ssh`** (openssh-client, with the
system-wide `safe.directory '*'` + nonroot passwd entry). FG-101 completes the
set with the four that are still missing: **`curl`**, **`gh`** (GitHub CLI),
**`rsync`**, and **`jq`**.

Verified absent today: `gh` is in no Forge image, and the
`base/node-slim-trixie` chain installs only `ca-certificates` + `dumb-init` +
`/hc` + (via FG-099/FG-100) `python3 git openssh-client` — so `curl`, `gh`,
`rsync`, and `jq` all fail with `not found` in the current runtime.

## 9 canonical answers

See `_9-questions.md` for the question set.

1. **Who** — ops / the operator running Paperclip's local-CLI agent adapters
   (`paperclip-full-trixie`). Concretely the homelab `paperclip-hermes` stack,
   where agents operate on the bind-mounted host repos under `/home/deploy/git`
   and reach GitHub + the network during a task.
2. **When** — an agent (or its helper scripts) inside Paperclip runs a GitHub
   operation `git` can't express (`gh pr create`, `gh pr view`, `gh run watch`,
   `gh api …`), fetches over HTTP (`curl …`), syncs files/trees
   (`rsync -a …`), or parses a JSON response/config (`… | jq …`).
3. **What success looks like** — `curl`, `gh`, `rsync`, and `jq` all resolve on
   `PATH` inside the runtime and exit 0 on their version/self-test invocations;
   `gh` reports a 2.x version; together with FG-100's `git`/`ssh` the full
   `git / curl / gh / ssh / rsync / jq` toolset is present. `gh` authenticates
   from the standard `GH_TOKEN` / `GITHUB_TOKEN` env the operator supplies at
   deploy (never baked).
4. **Urgency** — quality-of-life / correctness. The live full variant is
   deployed; agents can do local git work (FG-100) but cannot drive GitHub,
   make plain HTTP calls, sync trees, or parse JSON without this. Not
   security-critical.
5. **Happy path** —
   1. Daily cron rebuilds `paperclip-full-trixie`. The runtime apt block now
      installs `curl rsync jq` alongside the FG-100 git toolchain. In the
      builder stage, `gh`'s latest release is resolved via the GitHub API
      (FG-050 pattern, same as `PAPERCLIP_VERSION`), its `linux_amd64` tarball
      is downloaded and SHA256-verified against the release's official
      `checksums.txt`, and `bin/gh` is extracted; the runtime gets it by
      `COPY --from=builder`.
   2. Operator pulls the new digest and sets `GH_TOKEN` (or `GITHUB_TOKEN`) in
      the deployment env. Agents in the container run `gh …`, `curl …`,
      `rsync …`, `jq …` with no "not found".
6. **Edge cases / failure modes** —
   - **`gh` not in Debian** — `gh` ships no package in trixie's archive. Rather
     than add GitHub's third-party apt repo + GPG key to the published runtime,
     the builder stage downloads the official release tarball and
     **SHA256-verifies it against the release's own `checksums.txt`** (nextcloud
     FG-095 verify pattern), then COPYs the single static-ish Go binary in. No
     third-party apt source persists in the image.
   - **`curl` / `rsync` / `jq` are in Debian** — plain apt packages, so they
     join the one existing runtime `apt-get install` line; no download, no SHA
     pin, auto-patched by the base chain's daily `apt-get upgrade`.
   - **Latest-tracking vs pinned (`gh`)** — this image already tracks "latest"
     by design (`image.yaml tag: "latest"`; the Dockerfile resolves
     `PAPERCLIP_VERSION` latest-at-build-time). `gh` follows the same model:
     empty-default `ARG GH_VERSION=` → resolve latest each build (daily cron
     keeps it current); the operator can pin `--build-arg GH_VERSION=vX.Y.Z`
     for a reproducible build. Each build still SHA-verifies whatever version
     it resolved.
   - **Auth / credentials** — no token, SSH key, or `gh` host config is baked;
     `gh` reads `GH_TOKEN` / `GITHUB_TOKEN` from the deploy env. Mirrors
     FG-100's "identity supplied at deploy" stance.
   - **GitHub API rate limit on shared CI IPs** — the build-time latest-release
     resolution and the tarball/checksum fetch reuse the existing
     `ARG GITHUB_TOKEN` (already threaded for `PAPERCLIP_VERSION`) for the
     5000/hr authenticated limit.
   - **New CVEs** — `curl`/`libcurl` + `rsync` + `jq` + `gh`'s vendored Go deps
     widen the dpkg + binary closure; absorbed by the existing
     `scan.nonzero-accepted` baseline (regression gate fires only on NEW
     CRITICALs).
7. **Out of scope** —
   - `paperclip-slim-trixie` (lean HTTP-adapter core stays free of these;
     full-variant only).
   - `gh` auth material, host config, or extensions (`gh extension install …`)
     baked into the image — supplied / performed at deploy time.
   - Other clients beyond the named set (`wget`, `httpie`, `glab`, `yq`, …).
8. **How we know it's done** — see Gherkin below;
   `tests/acceptance/test_FG_101_paperclip-full-agent-tools.sh`.
9. **Capabilities delivered or extended** —

   - NEW `image.paperclip-agent-tools` — `paperclip-full-trixie` ships `curl`,
     `gh` (GitHub CLI 2.x), `rsync`, and `jq` in its runtime, completing the
     `git / curl / gh / ssh / rsync / jq` agent toolset (git + ssh delivered by
     FG-100's `image.paperclip-git-ops`). `curl`/`rsync`/`jq` come from the
     Debian archive; `gh` is downloaded + SHA256-verified from its official
     release in the builder stage and COPY'd in (no third-party apt repo). `gh`
     auth is supplied at deploy via `GH_TOKEN` / `GITHUB_TOKEN`.
   - EXT `image.paperclip-full` — the full variant's runtime surface grows the
     GitHub / HTTP / sync / JSON toolchain, alongside FG-100's git toolchain.

## Gherkin acceptance

```
Scenario: curl, gh, rsync and jq are present in the runtime
  Given a built paperclip-full-trixie image
  When I run `curl --version`, `gh --version`, `rsync --version`, `jq --version`
  Then all exit 0
   And gh reports a 2.x version

Scenario: the full git/curl/gh/ssh/rsync/jq toolset resolves on PATH
  Given a built paperclip-full-trixie image
  When I resolve each of git, curl, gh, ssh, rsync, jq on PATH
  Then every one resolves to an executable

Scenario: gh is a forge-built binary, not a third-party apt install
  Given the paperclip-full-trixie Dockerfile
  When I inspect how gh is provisioned
  Then gh is downloaded from its official release and SHA256-verified in the builder stage
   And no GitHub third-party apt source or signing key is added to the runtime

Scenario: curl, rsync and jq come from the Debian archive in the runtime apt block
  Given the paperclip-full-trixie Dockerfile
  When I inspect the runtime apt block
  Then it installs curl, rsync and jq alongside the FG-100 git toolchain
```

## References

- Plan: `docs/plan/FG-101-paperclip-full-agent-tools-plan.md`
- Red test: `tests/acceptance/test_FG_101_paperclip-full-agent-tools.sh`
- Capabilities: see `docs/specs/CAPABILITIES.md` (`image.paperclip-agent-tools`)
- Sibling: FG-100 (`image.paperclip-git-ops`) — git + openssh-client + safe.directory
