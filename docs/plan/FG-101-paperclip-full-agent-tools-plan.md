# FG-101 — Plan: paperclip-full-trixie agent CLI toolchain (curl, gh, rsync, jq)

**Story**: [`docs/stories/FG-101-paperclip-full-agent-tools.md`](../stories/FG-101-paperclip-full-agent-tools.md)
**Status**: in-progress
**Branch**: `feat/FG-101-paperclip-full-agent-tools`

## Design delta

The target agent toolset for `paperclip-full-trixie` is
**git / curl / gh / ssh / rsync / jq**. FG-100 delivered `git` + `ssh`
(openssh-client) with the system-wide `safe.directory '*'` + nonroot passwd
entry. FG-101 completes the set with `curl`, `gh`, `rsync`, `jq`, provisioned
by the route that matches each tool's distribution:

- **`curl`, `rsync`, `jq` — runtime apt block.** All three are Debian-archive
  packages, so they join the existing single runtime `RUN apt-get … install`
  line, which becomes `python3 git openssh-client curl rsync jq`. Debian-native
  and auto-patched by the daily `apt-get upgrade` already in the base chain.

- **`gh` — builder download + SHA256-verify + `COPY --from=builder`.** The
  GitHub CLI ships **no package in Debian trixie**. Two routes exist: GitHub's
  third-party apt repo (`cli.github.com`), or the official release tarball. We
  take the tarball route in the **builder** stage — which already has `curl` +
  `jq` and already resolves `PAPERCLIP_VERSION` via the GitHub API — so no
  third-party apt source or signing key ever lands in the published runtime.
  The builder:
  1. Resolves the target `gh` tag. Empty-default `ARG GH_VERSION=` → latest via
     `api.github.com/repos/cli/cli/releases/latest` (FG-050 pattern, reusing
     the existing `ARG GITHUB_TOKEN`). Operator may pin `--build-arg
     GH_VERSION=vX.Y.Z`.
  2. Downloads `gh_<ver>_linux_amd64.tar.gz` **and** the release's
     `gh_<ver>_checksums.txt`, then `sha256sum -c` the tarball's line
     (nextcloud FG-095 verify-against-official-checksum pattern). Note the
     asset version string drops the tag's leading `v` (tag `v2.106.1` →
     `gh_2.106.1_linux_amd64.tar.gz`).
  3. Extracts `gh_<ver>_linux_amd64/bin/gh` to `/usr/local/bin/gh`.

  The runtime then `COPY --from=builder /usr/local/bin/gh /usr/local/bin/gh`.
  `gh` is a Go binary dynamically linked only against glibc, which
  `base/node-slim-trixie` already provides.

`gh` reads its token from `GH_TOKEN` / `GITHUB_TOKEN` at runtime; nothing is
baked. Scope is `paperclip-full-trixie` only — `paperclip-slim-trixie` stays
the lean HTTP-adapter core.

**Why latest-at-build-time for `gh` (not a hard pin):** this image is
latest-tracking by design — `image.yaml` is `tag: "latest"` and the Dockerfile
already resolves its primary payload (`PAPERCLIP_VERSION`) to the newest
release each build. Pinning `gh` would be *inconsistent* with how the image
treats its own payload and would let `gh` rot between manual bumps, against
Forge's continuously-patched value. Every build still SHA256-verifies the exact
version it resolved, so "latest" never means "unverified".

## Alternatives rejected

- **GitHub's third-party apt repo for `gh`** (`cli.github.com` + its signing
  key). Would auto-patch `gh` via the daily `apt-get upgrade`, but persists a
  non-Debian apt source + GPG key in the published runtime — a supply-chain
  surface Forge deliberately minimizes. The builder-download + COPY route keeps
  the runtime's apt sources Debian-only while still SHA-verifying `gh`.
- **Hard-pinned `ARG GH_VERSION=vX.Y.Z`** as the default. Rejected as the
  default (see "Why latest-at-build-time"); kept as an operator override for
  reproducible builds.
- **`gh` via Debian / `curl` via builder-COPY.** Each tool uses the route that
  fits it: Debian-archive tools (`curl`/`rsync`/`jq`) via apt (simpler, shared
  libs resolved by apt, auto-patched); Debian-absent tools (`gh`) via the
  verified download. Mixing them the other way adds needless complexity.
- **Install in `base/node-slim-trixie`.** Same reasoning as FG-100: would push
  these onto every Node consumer (uptime-kuma, prometheus UI-builder stages,
  slim Paperclip) that doesn't need them. Keep it in the full variant.
- **Baking a `GH_TOKEN` or `gh auth` host config.** Secret material in an image
  is a non-starter; `gh` reads the env at deploy.

## Breaking changes

None. No change to the verify command, the pull reference
(`ghcr.io/bboortz/paperclip-full-trixie:latest`), tag naming, or attestation
format. Purely additive runtime surface. The dpkg + binary closure (and
therefore the SBOM + scan) grows; absorbed by the existing
`scan.nonzero-accepted` baseline.

## Merge plan

Full `make check` matrix (`memory/workflow.md § Blocking gates`). No waivers.
Image-touching, so CI also runs `make build && make scan && make verify` for
`paperclip-full-trixie`. The acceptance test's heavy build+smoke section is
gated behind `FG101_SKIP_BUILD=1` for fast local structural runs; CI runs it
unset. `scan-baseline.json` may need a refresh if `curl`/`gh`/`rsync`/`jq`
pull in a new CRITICAL — handled in CI against the freshly built digest.

PROMISES.yaml gains one promise (`tooling.agent-tools`), so its `version:`
bumps `0.2 → 0.3` to satisfy `verify-promises-version-bump`.

## Rollout plan

Default path: `dev` → `main` (CI fast-forward) → next 03:00 UTC cron rebuilds
and publishes `paperclip-full-trixie:latest`. The homelab picks up the new
digest on its next pull; no homelab compose change required (`GH_TOKEN` is set
in the existing deployment env when GitHub-driving agents need it).

## Shipping evidence

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: curl, gh, rsync, jq present in the runtime | `tests/acceptance/test_FG_101_paperclip-full-agent-tools.sh` (§1,§4) + `images/paperclip-full-trixie/tests/smoke_agent_tools.sh` | ⚠️ |
| Scenario: full git/curl/gh/ssh/rsync/jq toolset resolves on PATH | `tests/acceptance/test_FG_101_paperclip-full-agent-tools.sh` (§4) + `images/paperclip-full-trixie/tests/smoke_agent_tools.sh` | ⚠️ |
| Scenario: gh forge-built + SHA-verified, no third-party apt | `tests/acceptance/test_FG_101_paperclip-full-agent-tools.sh` (§1) | ⚠️ |
| Scenario: curl/rsync/jq from Debian archive in runtime apt block | `tests/acceptance/test_FG_101_paperclip-full-agent-tools.sh` (§1) | ⚠️ |
| CAP `image.paperclip-agent-tools` | `tests/acceptance/test_FG_101_paperclip-full-agent-tools.sh` + `docs/specs/CAPABILITIES.md#imagepaperclip-agent-tools` + `images/paperclip-full-trixie/PROMISES.yaml` | ⚠️ |
| CAP `image.paperclip-full` (EXT) | `images/paperclip-full-trixie/PROMISES.yaml` + `docs/specs/CAPABILITIES.md#imagepaperclip-full` | ⚠️ |
