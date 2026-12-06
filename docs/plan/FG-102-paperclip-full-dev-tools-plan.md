# FG-102 — Plan: paperclip-full-trixie build/scan dev toolchain (make, gitleaks, zig)

**Story**: [`docs/stories/FG-102-paperclip-full-dev-tools.md`](../stories/FG-102-paperclip-full-dev-tools.md)
**Status**: in-progress
**Branch**: `feat/FG-102-paperclip-full-dev-tools`

## Design delta

The agent toolchain in `paperclip-full-trixie` already covers git + network
(`git`/`ssh` FG-100; `curl`/`gh`/`rsync`/`jq` FG-101). FG-102 adds the
**build/scan** half — `make`, `gitleaks`, `zig` — each by the route that
matches its distribution:

- **`make` — runtime apt block.** Debian-archive package, so it joins the
  existing single runtime `RUN apt-get … install` line, which becomes
  `python3 git openssh-client curl rsync jq make`. Debian-native, auto-patched
  by the daily `apt-get upgrade` already in the base chain.

- **`gitleaks` — builder download + SHA256-verify + `COPY --from=builder`.**
  Not packaged in Debian trixie. Exactly FG-101's `gh` route in the **builder**
  stage (which already has `curl` + `jq` and resolves `PAPERCLIP_VERSION` /
  `GH_VERSION` via the GitHub API), so no third-party apt source lands in the
  published runtime. The builder:
  1. Resolves the target `gitleaks` tag. Empty-default `ARG GITLEAKS_VERSION=`
     → latest via `api.github.com/repos/gitleaks/gitleaks/releases/latest`
     (reusing `ARG GITHUB_TOKEN`). Operator may pin `--build-arg
     GITLEAKS_VERSION=vX.Y.Z`.
  2. Downloads `gitleaks_<ver>_linux_x64.tar.gz` **and** the release's
     `gitleaks_<ver>_checksums.txt`, then `sha256sum -c` the tarball's line.
     **Two asset traps** (both validated live before wiring, the way FG-101's
     `gh` filename bug was caught): the amd64 arch slug is **`x64`** (not
     `amd64`), and the tarball holds the `gitleaks` binary at its **root** (no
     `bin/` subdir — `tar -xzf … gitleaks`, not `…/bin/gitleaks`). The asset
     version string drops the tag's leading `v` (tag `v8.30.1` →
     `gitleaks_8.30.1_linux_x64.tar.gz`).
  3. Installs the binary to `/usr/local/bin/gitleaks`; runtime
     `COPY --from=builder /usr/local/bin/gitleaks /usr/local/bin/gitleaks`.
  `gitleaks` is a static Go binary (no dynamic deps).

- **`zig` — `COPY --from` the forge `builder/zig-trixie` image.** Zig ships no
  Debian package and no Debian-based Docker Hub image — the reason
  `pre-builder/zig-slim-trixie` installs it from the ziglang.org tarball with a
  committed SHA256 (FG-072). Instead of re-pinning that tarball a **second**
  time, FG-102 adds a stage `FROM ${BUILDER_ZIG_REF} AS zig-toolchain` and
  `COPY --from=zig-toolchain /usr/local/zig /usr/local/zig` into the runtime,
  re-creating the `/usr/local/bin/zig` symlink. This is the **same pattern this
  Dockerfile already uses for the Rust toolchain** (`FROM ${BUILDER_RUST_REF}
  AS rust-toolchain` → `COPY --from=rust-toolchain …`). `BUILDER_ZIG_REF` is
  already in `_KNOWN_REF_ARGS` (reserved by FG-071); FG-102 is its first
  consumer. The dep-graph gains an edge `paperclip-full-trixie →
  builder/zig-trixie` automatically (the `ARG *_REF=ghcr.io/bboortz/…` parse).

Scope is `paperclip-full-trixie` only — `paperclip-slim-trixie` stays the lean
HTTP-adapter core.

**Why COPY-from-forge-image for `zig` (not the ziglang.org tarball):** reuses
the already forge-signed + SHA-verified toolchain, keeps **one** place to bump
the Zig version fleet-wide (`pre-builder/zig-slim-trixie`'s `ARG ZIG_VERSION` /
`ARG ZIG_SHA256`), avoids a divergent second SHA pin, and matches the
tier model — `builder/*` (L2) images exist to be `COPY --from` targets in
multi-stage builds.

**Why latest-at-build-time for `gitleaks` (not a hard pin):** identical
reasoning to FG-101's `gh` — this image is latest-tracking by design, so a hard
pin would be inconsistent with how it treats `PAPERCLIP_VERSION` / `GH_VERSION`
and would let `gitleaks` rot between manual bumps. Every build still
SHA256-verifies the exact version it resolved.

## Alternatives rejected

- **ziglang.org tarball for `zig` (the FG-072 route, repeated here).** Would
  make `paperclip-full-trixie` a second consumer of `ziglang.org/download` with
  its own `ARG ZIG_VERSION` + `ARG ZIG_SHA256` — a second place to bump Zig and
  a SHA pin that can silently drift from `pre-builder/zig-slim-trixie`'s.
  Rejected in favour of `COPY --from=builder/zig-trixie`, reusing the
  forge-signed toolchain (and matching the in-file Rust precedent).
- **`gitleaks` via a third-party apt repo.** Same supply-chain objection as
  FG-101's `gh`: persists a non-Debian apt source in the published runtime. The
  builder-download + COPY route keeps runtime apt sources Debian-only while
  still SHA-verifying the binary.
- **Hard-pinned `ARG GITLEAKS_VERSION=vX.Y.Z` as the default.** Rejected as the
  default (see "Why latest-at-build-time"); kept as an operator override for
  reproducible builds.
- **Install `make` via build-essential.** `make` alone is the Debian package we
  need; pulling `build-essential` (gcc/g++/dpkg-dev/…) would bloat the runtime
  for a C compiler the agent gets from `zig cc` anyway.
- **Install in `base/node-slim-trixie`.** Same reasoning as FG-100/101: would
  push these onto every Node consumer (uptime-kuma, prometheus UI-builder
  stages, slim Paperclip) that doesn't need them. Keep it in the full variant.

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
gated behind `FG102_SKIP_BUILD=1` for fast local structural runs; CI runs it
unset. The build now also pulls `builder/zig-trixie:latest` (already in the
`publish-builders` tier, ahead of `publish-derivatives`). `scan-baseline.json`
may need a refresh if `make`/`gitleaks`/`zig` pull in a new CRITICAL — handled
in CI against the freshly built digest.

`PROMISES.yaml` gains one promise (`tooling.dev-tools`), so its `version:`
bumps `0.3 → 0.4` to satisfy `verify-promises-version-bump`. `discover-tests.sh`
+ `discover-affected-tests.sh` get a `FG-102 → 30-min` heavy-build cell timeout
(the FG-101 CI-timeout lesson — the paperclip-full build is ~14 min cold and
exceeds the 15-min default). `scripts/_upstream_sources.py` registers
`github.com/gitleaks/gitleaks` (zig is a forge-image dep, not an L0.1 source,
so no ziglang.org entry here). `make dep-graph` regenerates the graph for the
new `builder/zig-trixie` edge.

## Rollout plan

Default path: `dev` → `main` (CI fast-forward via `ci-release.yml`, `VERSION`
bumped at release time) → next 03:00 UTC cron rebuilds and publishes
`paperclip-full-trixie:latest`. The homelab picks up the new digest on its next
pull; no homelab compose change required.

## Shipping evidence

Build-time risk retired before wiring (the FG-101 "validate live" lesson):
`gitleaks` download/verify/extract flow exercised end-to-end against the real
v8.30.1 release (asset `gitleaks_8.30.1_linux_x64.tar.gz`, `sha256sum -c` OK,
binary at tarball root, `gitleaks version` → `8.30.1`); `builder/zig-trixie:latest`
confirmed to carry `/usr/local/zig/zig` (0.17.1) with `zig cc` compiling + running
a C program standalone.

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: make from Debian archive in runtime apt block | `tests/acceptance/test_FG_102_paperclip-full-dev-tools.sh` (§1) | ✅ |
| Scenario: gitleaks forge-built + SHA-verified, no third-party apt | `tests/acceptance/test_FG_102_paperclip-full-dev-tools.sh` (§1) | ✅ |
| Scenario: zig COPY'd from builder/zig-trixie, no ziglang.org fetch | `tests/acceptance/test_FG_102_paperclip-full-dev-tools.sh` (§1) | ✅ |
| Scenario: make, gitleaks, zig present in the runtime | `tests/acceptance/test_FG_102_paperclip-full-dev-tools.sh` (§4) + `images/paperclip-full-trixie/tests/smoke_dev_tools.sh` | ✅ CI §4 |
| Scenario: build/scan toolset resolves on PATH | `tests/acceptance/test_FG_102_paperclip-full-dev-tools.sh` (§4) + `images/paperclip-full-trixie/tests/smoke_dev_tools.sh` | ✅ CI §4 |
| CAP `image.paperclip-dev-tools` | `tests/acceptance/test_FG_102_paperclip-full-dev-tools.sh` + `docs/specs/CAPABILITIES.md#imagepaperclip-dev-tools` + `images/paperclip-full-trixie/PROMISES.yaml` | ✅ |
| CAP `image.paperclip-full` (EXT) | `images/paperclip-full-trixie/PROMISES.yaml` + `docs/specs/CAPABILITIES.md#imagepaperclip-full` | ✅ |

(The two "✅ CI §4" rows are structurally green locally; the heavy build + smoke
+ PATH resolution run in CI's acceptance matrix, the gated `FG102_SKIP_BUILD`
section, per the merge plan.)
