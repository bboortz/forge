---
id: FG-102
slug: paperclip-full-dev-tools
status: in-progress        # draft → ready → in-progress → shipped
owner: bboortz
created: 2026-12-06
---

# FG-102 — paperclip-full-trixie: add the build/scan dev toolchain (make, gitleaks, zig)

For the operator running `paperclip-full-trixie` as an agent control plane
(the homelab `paperclip-hermes` stack): beyond the git + network toolset
(FG-100 `git`/`ssh`, FG-101 `curl`/`gh`/`rsync`/`jq`), the bundled agent CLIs
need a small set of **build / scan** tools to actually work on code —
orchestrate builds (`make`), compile / cross-compile a C-or-Zig target
(`zig`, including `zig cc`), and scan a working tree for leaked secrets before
pushing (`gitleaks`). FG-102 adds **`make`**, **`gitleaks`**, and **`zig`**.

Verified absent today: the runtime apt block installs only
`python3 git openssh-client curl rsync jq` (FG-099/100/101) and the
`base/node-slim-trixie` chain adds only `ca-certificates` + `dumb-init` + `/hc`
— so `make`, `gitleaks`, and `zig` all fail with `not found` in the current
runtime. `gitleaks` is in no Forge image; `zig` exists only inside the forge
Zig toolchain images (`pre-builder/zig-slim-trixie`, `builder/zig-trixie`).

## 9 canonical answers

See `_9-questions.md` for the question set.

1. **Who** — ops / the operator running Paperclip's local-CLI agent adapters
   (`paperclip-full-trixie`). Concretely the homelab `paperclip-hermes` stack,
   where agents operate on the bind-mounted host repos under `/home/deploy/git`
   and build / scan code during a task.
2. **When** — an agent (or its helper scripts) inside Paperclip runs a project
   build (`make …`), compiles or cross-compiles a native target
   (`zig build`, `zig cc …`), or scans a checkout for committed secrets before
   opening a PR (`gitleaks detect …`, `gitleaks git …`).
3. **What success looks like** — `make`, `gitleaks`, and `zig` all resolve on
   `PATH` inside the runtime and exit 0 on their version/self-test invocations;
   `gitleaks` reports an 8.x version and `zig` reports its toolchain version.
   Together with FG-100/FG-101 the agent toolchain now spans
   git/network (`git`/`curl`/`gh`/`ssh`/`rsync`/`jq`) **and** build/scan
   (`make`/`gitleaks`/`zig`).
4. **Urgency** — quality-of-life / correctness. The live full variant is
   deployed; agents can drive git + GitHub + the network (FG-100/101) but
   cannot orchestrate a build, compile a native target, or pre-flight a
   secret-scan without this. Not security-critical.
5. **Happy path** —
   1. Daily cron rebuilds `paperclip-full-trixie`. The runtime apt block now
      installs `make` alongside the FG-100/101 toolchain. In the builder stage,
      `gitleaks`' latest release is resolved via the GitHub API (FG-050 /
      FG-101 `gh` pattern), its `linux_x64` tarball is downloaded and
      SHA256-verified against the release's official `checksums.txt`, and the
      `gitleaks` binary extracted; the runtime gets it by `COPY --from=builder`.
      The `zig` toolchain is `COPY`'d from the forge `builder/zig-trixie` image
      (the same route this Dockerfile already uses for the Rust toolchain) and
      symlinked onto `PATH`.
   2. Operator pulls the new digest. Agents in the container run `make …`,
      `gitleaks …`, `zig …` with no "not found".
6. **Edge cases / failure modes** —
   - **`make` is in Debian** — plain apt package (`make`), so it joins the one
     existing runtime `apt-get install` line; no download, no SHA pin,
     auto-patched by the base chain's daily `apt-get upgrade`.
   - **`gitleaks` not in Debian** — ships no package in trixie's archive. Same
     stance as FG-101's `gh`: rather than add a third-party apt repo, the
     builder stage downloads the official release tarball and
     **SHA256-verifies it against the release's own `checksums.txt`**, then
     COPYs the single static Go binary in. Gotchas (both caught before wiring):
     the amd64 asset's arch slug is **`x64`** (not `amd64`), and the binary
     sits at the **tarball root** (no `bin/` subdir, unlike `gh`).
   - **`zig` not in Debian** — Zig ships no Debian package and no Debian-based
     Docker Hub image (the reason `pre-builder/zig-slim-trixie` installs it
     from the ziglang.org tarball with a committed SHA256, FG-072). Rather than
     re-pin that tarball a **second** time here, FG-102 `COPY`s the already
     forge-signed, SHA-verified `zig` toolchain from `builder/zig-trixie` — the
     exact route this Dockerfile already uses for the Rust toolchain
     (`COPY --from=rust-toolchain …`). No new ziglang.org pin, no second place
     to bump the Zig version. `zig` produces fully static binaries and is
     itself dynamically linked only against glibc, which `base/node-slim-trixie`
     provides.
   - **Latest-tracking vs pinned (`gitleaks`)** — this image tracks "latest" by
     design (`image.yaml tag: "latest"`; the Dockerfile resolves
     `PAPERCLIP_VERSION` + `GH_VERSION` latest-at-build-time). `gitleaks`
     follows the same model: empty-default `ARG GITLEAKS_VERSION=` → resolve
     latest each build (daily cron keeps it current); the operator can pin
     `--build-arg GITLEAKS_VERSION=vX.Y.Z` for a reproducible build. Each build
     still SHA-verifies whatever version it resolved.
   - **`zig` version pin lives upstream** — the Zig version is owned by
     `pre-builder/zig-slim-trixie` (`ARG ZIG_VERSION` + `ARG ZIG_SHA256`);
     `paperclip-full-trixie` inherits whatever `builder/zig-trixie` carries, so
     there is exactly one place to bump Zig fleet-wide.
   - **GitHub API rate limit on shared CI IPs** — the build-time
     latest-release resolution + tarball/checksum fetch for `gitleaks` reuse
     the existing `ARG GITHUB_TOKEN` (already threaded for `PAPERCLIP_VERSION`
     + `GH_VERSION`) for the 5000/hr authenticated limit.
   - **New CVEs / size** — `make` widens the dpkg closure; `gitleaks` + the
     `zig` toolchain tree (~0.15 GB) widen the binary closure. Absorbed by the
     existing `scan.nonzero-accepted` baseline (regression gate fires only on
     NEW CRITICALs) and comfortably under the 8 GB size ceiling (~6.4 GB
     measured).
7. **Out of scope** —
   - `paperclip-slim-trixie` (lean HTTP-adapter core stays free of these;
     full-variant only).
   - A forge `builder/` consumer or a second ziglang.org pin for Zig — the
     toolchain is reused from `builder/zig-trixie` via `COPY --from`.
   - `gitleaks` config / allowlists (`.gitleaks.toml`) or `zig` project
     scaffolding baked into the image — supplied at deploy / per-repo.
   - Other build/scan tools beyond the named set (`cmake`, `ninja`, `trufflehog`,
     `cargo`/`rustc` on `PATH`, …).
8. **How we know it's done** — see Gherkin below;
   `tests/acceptance/test_FG_102_paperclip-full-dev-tools.sh`.
9. **Capabilities delivered or extended** —

   - NEW `image.paperclip-dev-tools` — `paperclip-full-trixie` ships `make`,
     `gitleaks` (8.x), and `zig` in its runtime: the build/scan half of the
     agent toolchain (orchestrate builds, compile/cross-compile, secret-scan a
     checkout). `make` comes from the Debian archive; `gitleaks` is downloaded
     + SHA256-verified from its official release in the builder stage and
     COPY'd in (no third-party apt repo); `zig` is COPY'd from the forge
     `builder/zig-trixie` toolchain image (no second ziglang.org pin).
   - EXT `image.paperclip-full` — the full variant's runtime surface grows the
     build/scan toolchain, alongside FG-100's git toolchain and FG-101's
     GitHub/HTTP/sync/JSON toolchain.

## Gherkin acceptance

```
Scenario: make, gitleaks and zig are present in the runtime
  Given a built paperclip-full-trixie image
  When I run `make --version`, `gitleaks version`, `zig version`
  Then all exit 0
   And gitleaks reports an 8.x version

Scenario: the build/scan toolset resolves on PATH
  Given a built paperclip-full-trixie image
  When I resolve each of make, gitleaks, zig on PATH
  Then every one resolves to an executable

Scenario: gitleaks is a forge-built binary, not a third-party apt install
  Given the paperclip-full-trixie Dockerfile
  When I inspect how gitleaks is provisioned
  Then gitleaks is downloaded from its official release and SHA256-verified in the builder stage
   And no third-party apt source or signing key is added to the runtime

Scenario: zig is COPY'd from the forge builder image, not re-downloaded
  Given the paperclip-full-trixie Dockerfile
  When I inspect how zig is provisioned
  Then zig is COPY'd from the builder/zig-trixie forge image
   And no ziglang.org tarball is fetched in this image

Scenario: make comes from the Debian archive in the runtime apt block
  Given the paperclip-full-trixie Dockerfile
  When I inspect the runtime apt block
  Then it installs make alongside the FG-100/101 toolchain
```

## References

- Plan: `docs/plan/FG-102-paperclip-full-dev-tools-plan.md`
- Red test: `tests/acceptance/test_FG_102_paperclip-full-dev-tools.sh`
- Capabilities: see `docs/specs/CAPABILITIES.md` (`image.paperclip-dev-tools`)
- Siblings: FG-100 (`image.paperclip-git-ops`) — git + ssh; FG-101
  (`image.paperclip-agent-tools`) — curl + gh + rsync + jq
- Zig toolchain source: FG-072 (`pre-builder/zig-slim-trixie` +
  `builder/zig-trixie`)
