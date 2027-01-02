*Locked design decisions for Forge. Source: README + initial scoping.*

## Base distribution — Debian trixie (not Wolfi, not Alpine)

Forge targets workloads that need glibc compatibility: existing `.so` assumptions, Debian packaging conventions, regulated environments requiring a Debian CVE tracking baseline (BSI, Common Criteria). Chainguard already serves the Wolfi/musl niche well — Forge does not compete there.

Consequence: our scanner coverage is NVD + Debian Security Tracker. Not Wolfi advisories, not Alpine SecDB.

### Exception — Alpine (FG-079, FG-080, FG-096)

Debian trixie remains the default. Alpine is accepted **case-by-case** for specific images that genuinely benefit from musl/busybox sizing OR are direct-FROM-upstream variants of a canonical Alpine-based application image. Three precedents (grouped because they share the Alpine-SecDB scanner surface):

- **`pre-builder/alpine-3` + `base/alpine-3` + `nginx-scratch-alpine` (FG-079 / FG-080)** — Alpine OS family for size-sensitive scratch-musl workloads. `nginx-scratch-alpine` ships ~15 MB vs nginx-scratch-trixie's ~22 MB. Rebuilt on forge's Alpine chain (`pre-builder/alpine-3` → `base/alpine-3` → runtime). Scanner coverage switches to Alpine SecDB; apk-upgrade cadence tracks Alpine stable branch.
- **`nextcloud-app-fpm-alpine` (FG-096, 2026-11-29)** — direct-FROM-upstream variant of `nextcloud:35-fpm-alpine`. Allowlisted via `_UPSTREAM_FROM_RUNTIME_EXEMPTIONS` (parasitic-upstream-runtime pattern, see CAPABILITIES § `arch.parasitic-upstream-runtime`). **Distinct from** FG-079/FG-080's Alpine-OS-family route: FG-096 does NOT consume `pre-builder/alpine-3` or `base/alpine-3` — it FROMs the application-upstream image directly, applying only `apk upgrade` + ffmpeg + fcgi + the two homelab PHP configs on top. Rationale: Nextcloud is an application, upstream's `nextcloud:fpm` IS the canonical install path (with 58 PHP modules + full `/entrypoint.sh` for staging + `occ upgrade`), and the FG-095 trixie attempt to rebuild from source proved the maintenance liability (~500 lines of entrypoint + extension tracking) wasn't justified by the 0-48h CVE-response edge over upstream's own daily rebuilds. FG-095's `nextcloud-app-fpm-trixie` remains published as a sibling (user decision); `pre-builder/php-fpm-trixie` stays as reserved infra.

**Policy for future Alpine additions**:
- Default is still Debian trixie. Alpine is reached for only when (a) musl/busybox sizing is the explicit requirement (OS-family route), OR (b) upstream's canonical Docker image is Alpine-based and the parasitic-upstream-runtime pattern applies (direct-FROM route).
- Alpine scanner coverage is NVD + Alpine SecDB (grype's `alpine` matcher). Both scan regression + nightly `verify-published` already handle it.
- OS-family route (FG-079/FG-080 pattern): single forge pre-builder per family (`pre-builder/alpine-3`); downstream Alpine-needing images FROM the pre-builder's child base (`base/alpine-3`).
- Direct-FROM-upstream route (FG-096 pattern): upstream tag added to `_UPSTREAM_FROM_RUNTIME_EXEMPTIONS` with the single consumer image named explicitly. Allowlist in `_UPSTREAM_ALLOWLIST`; drift-guard `_EXPECTED` is unchanged (not a pre-builder anchor).

### Exception — Ubuntu (FG-051, 2026-11-14)

Debian trixie remains the default. Ubuntu is accepted **case-by-case** for specific images with Ubuntu-specific library requirements that trixie doesn't satisfy. First precedent:

- **`ubuntu-slim-noble` (24.04 "noble", LTS until April 2029)** — Forge pre-builder FROMing `ubuntu:24.04`. Rationale: the GitHub Actions self-hosted runner (`actions/runner`) embeds a .NET 6 runtime whose `installdependencies.sh` only tries `libicu70-72`. Debian trixie ships `libicu76`; Ubuntu 24.04 ships `libicu74`. Picking Ubuntu for the runner image is the lowest-friction path vs patching upstream's installer or chasing a sid pin that would still rename on each libicu bump.

**Policy for future Ubuntu additions**:
- Default is still Debian trixie. Ubuntu is reached for only when a specific library or runtime pin makes it necessary, with the story documenting the reason.
- Ubuntu scanner coverage is NVD + Ubuntu CVE tracker (grype's `ubuntu` matcher). Our scan-regression gate already handles both ecosystems.
- Ubuntu images follow the same chain-depth + single-upstream-consumer invariants (FG-042): a single Forge pre-builder per family (`ubuntu-slim-noble`), downstream Ubuntu-needing images FROM the pre-builder, not `ubuntu:24.04` directly. Enforced by `scripts/verify-no-upstream-drift.sh`.
- One LTS release at a time. When Ubuntu 26.04 LTS ships (April 2026 cycle — tracked via a future story), we rev the pre-builder; no overlap window unless a consumer explicitly needs it.

### Exception — Debian sid (FG-058, 2026-11-15)

Debian trixie remains the default. Debian sid is accepted **case-by-case** when a specific CVE or feature requires it. First precedent:

- **`debian-slim-sid` pre-builder** — `FROM debian:sid-slim`. Zero consumers today; sits in the publish-pre-builders CI tier as infrastructure. Rationale: trixie occasionally ships CVE-exposed legacy-ABI packages that Debian explicitly won't fix (the trigger for FG-058 was libxml2 2.9.14's `<no-dsa>` UAF; sid preserves the same vulnerable `.so.2` ABI by design so a sid pin didn't help *in that specific case*). But future CVEs on packages where sid DOES ship a `.so.2`-compatible fix (curl, openssl rolling point releases, etc.) can land in a 30-min FG by consuming this pre-builder.

**Policy for `debian-slim-sid` consumption**:

- Default is still Debian trixie. Reach for sid only when a specific trixie package is stuck unfixed AND sid's version is ABI-compatible with the downstream consumer.
- Document the reason in the consumer image's story + reference FG-058's pre-builder.
- Rolling-release means scan-baseline.json drifts more than trixie's. Accept nonzero CRITICALs; daily cron re-resolves.
- Chain-depth invariant (FG-042) still applies: downstream images FROM `debian-slim-sid`, not `debian:sid-slim` directly. Enforced by `scripts/verify-no-upstream-drift.sh` (`_EXPECTED=6` as of FG-065; `debian:sid-slim` added to `_UPSTREAM_ANCHORS`).

## Language family image pairs (FG-065, 2026-11-17)

**Invariant**: every programming language family in the Forge fleet ships **two co-published images**:

- **`<lang>-slim-trixie`** — forge-rooted slim runtime pre-builder. FROMs the canonical upstream for that language (e.g. `golang:1.27-trixie`, `node:24-trixie-slim`, `python:3.14-slim-trixie`) + `apt-get upgrade` + `ca-certificates` + `dumb-init`. Sits in `publish-pre-builders` CI tier. Consumed by (a) downstream slim runtimes that need the language's runtime surface, and (b) the corresponding toolchain builder (dogfood). When no Debian-based Docker Hub upstream exists for a language (FG-072 precedent: Zig), the pre-builder FROMs `${DEBIAN_SLIM_REF}` and installs the toolchain from a pinned upstream tarball with committed SHA256 (see `_INTRA_LAYER_EXEMPTIONS` allowlist).
- **`forge-builder-<lang>-trixie`** — forge-rooted toolchain builder. FROMs the `<lang>-slim-trixie` pre-builder (never upstream directly) + installs the language toolchain surface needed to build from source (git, curl, jq, make/g++, syft, corepack for Node, etc.). Sits in `publish-builders` CI tier. Consumed only at builder-stage by scratch / slim derivatives.

**Current satisfying families** (post-FG-072):

| Language | Pre-builder | Builder | Dogfooded? |
|----------|------------|---------|-----------|
| Python | `python-slim-trixie` (FG-001) | `forge-builder-python-trixie` (FG-025) | ✅ FG-042 |
| Node | `node-slim-trixie` (FG-061) | `forge-builder-node-trixie` (FG-048) | ✅ FG-065 |
| Go | `go-slim-trixie` (FG-065) | `forge-builder-go-trixie` (FG-046) | ✅ FG-065 |
| Zig | `zig-slim-trixie` (FG-072) | `forge-builder-zig-trixie` (FG-072) | ✅ FG-072 |

The **"dedicated-toolchain exemption"** that previously allowed `forge-builder-{go,node}-trixie` to FROM upstream directly is RETIRED by FG-065. No builder bypasses a pre-builder.

**Tarball-install exception** (FG-072): Zig doesn't ship an official Debian-based Docker Hub image. `zig-slim-trixie` FROMs `${DEBIAN_SLIM_REF}` (the forge debian-slim-trixie pre-builder) and installs Zig from the pinned ziglang.org tarball with committed `ARG ZIG_VERSION` + `ARG ZIG_SHA256`. Consequences: (1) one narrow Rule 6 intra-tier exemption (`zig-slim-trixie` → `debian-slim-trixie`) in `verify-dockerfile-conformance.py`'s `_INTRA_LAYER_EXEMPTIONS`; (2) chain depth for Zig consumers is one hop deeper (5 hops at cap vs 4 for Python/Go/Node); (3) drift guard `_EXPECTED` stays at 6 (ARG-indirect FROM doesn't trip the literal-grep). Reusable for any future language whose upstream isn't a Debian-based Docker image — new exemptions must be named explicitly (no wildcard).

**Enforcement**: `scripts/verify-dockerfile-conformance.py` Rules 7 + 8 + 9:
- Rule 7: every `forge-builder-<lang>-trixie`'s last FROM must resolve to a forge-rooted image.
- Rule 8: literal `FROM <upstream>` is allowed only in pre-builder images + the explicit `_UPSTREAM_FROM_RUNTIME_EXEMPTIONS` allowlist (currently just `postgres-slim-trixie` → `postgres:18`).
- Rule 9: no `RUN` / `COPY` / `ADD` line references `docker.io` / `hub.docker.com` / `registry-1.docker.io` / `ghcr.io/library` (catches HTTP binary pulls that bypass FROM linting). Non-Docker-Hub URLs like `ziglang.org` are not caught (FG-072 ziglang.org tarball install stays silent).

**Policy for future language families** (Rust, Ruby, Java, …): land as a sibling pair in one PR. New `<lang>-slim-trixie/` + new `forge-builder-<lang>-trixie/`; builder FROMs pre-builder. If the language ships a Debian-based Docker Hub image: pre-builder FROMs it literally; `_EXPECTED` in the drift guard += 1; `_PRE_BUILDERS` + `_KNOWN_REF_ARGS` grow by one each. If the language ships only tarballs (FG-072 Zig precedent): pre-builder FROMs `${DEBIAN_SLIM_REF}` + ARG-indirect, adds a named entry to `_INTRA_LAYER_EXEMPTIONS`; `_EXPECTED` unchanged. No dedicated-toolchain exemptions in either case.

## Forge mirror tier (FG-066, 2026-11-17)

**Invariant**: `images/mirror/<name>/` is a reserved directory for **forge-signed zero-mod passthroughs** of external upstream tool images. GHCR repo is `ghcr.io/bboortz/mirror/<name>:<tag>`.

**Shape rules** (enforced by `scripts/verify-dockerfile-conformance.py` **Rule 10**):

- Dockerfile may contain ONLY: `FROM`, `ARG`, `LABEL`, `COPY --from=<stage>` directives.
- Forbidden: `RUN`, `ENV` (other than labels), `WORKDIR`, `CMD`, `USER`, `ADD`, `EXPOSE`, `HEALTHCHECK`, `VOLUME`, `SHELL`, `STOPSIGNAL`, `ONBUILD`, `ENTRYPOINT`.
- The only differences from upstream are the forge OCI label metadata + the cosign signature over the forge-built digest.

**Consumption**: mirrors are consumed ONLY via `COPY --from=<stage>` (never as FROM parents of runtimes). Downstream Dockerfiles declare `ARG <TOOL>_REF=ghcr.io/bboortz/mirror/<tool>:<tag>` + `FROM ${<TOOL>_REF} AS <tool>-src` + `COPY --from=<tool>-src ...`.

**CI tier**: `publish-mirrors` runs in parallel with `publish-pre-builders` (no mutual dependency); both block `publish-builders`. The 4-tier publish ordering from FG-042/FG-061/FG-065 grows to **5 tiers**.

**Current members** (post-FG-066):
- `mirror/syft` — passthrough of `anchore/syft:latest`; consumed by all three forge-builders.

**Candidates NOT in `mirror/`**:
- `hc` (`ghcr.io/bboortz/hc:<ver>`): forge-owned binary, not a mirror of an external image. Stays at its current path.
- `postgres-slim-trixie`: an actual runtime with `apt-upgrade` on top (not zero-mod). Stays in `_UPSTREAM_FROM_RUNTIME_EXEMPTIONS`.

**Policy for future mirrors** (Rust/Zig/Ruby/Java toolchains? grype? hadolint? terraform? cosign-cli?): land as a new `images/mirror/<name>/` dir following the Rule 10 shape. Add to `_FORGE_MIRRORS` in both `verify-dockerfile-conformance.py` and `image_from_graph.py`. Register the new `<NAME>_REF` ARG in `_KNOWN_REF_ARGS`. Downstream consumers' Dockerfiles flip `FROM upstream` to `FROM ${<NAME>_REF}`. Existing `publish-mirrors` CI tier picks up the new matrix entry automatically via `scripts/discover-images.sh mirrors`.

## PHP as runtime-only ecosystem anchor (FG-095, 2026-11-29)

**Not every upstream brought into the Forge fleet is a language family.** FG-065's `arch.language-family-image-pair` invariant requires `<lang>-slim-trixie` + `forge-builder-<lang>-trixie` for Go, Node, Python, Zig because those images are used BOTH at builder-stage (compile from source) AND at runtime. PHP is different: Nextcloud (the first PHP consumer in Forge) installs from upstream tarball — PHP applications are source-distributed, not compiled artifacts shipped from a builder. A `builder/php-trixie` would have zero consumers.

**FG-095 introduces a third adoption shape** alongside "language family" (Go/Node/Python/Zig) and "OS family" (Debian/Ubuntu/Alpine/Arch):

- **Runtime-only ecosystem anchor**: one `pre-builder/<name>` L1 image fronting the Docker Hub upstream for a specific runtime (not a toolchain). No sibling `builder/<name>` ships. Example: `pre-builder/php-fpm-trixie` fronts `php:8.3-fpm-trixie` with apt-upgrade + ca-certs + dumb-init. First consumer: `nextcloud-app-fpm-trixie`.

**When to use each shape**:

| Need | Shape |
|------|-------|
| Language used to compile other forge images (Go/Node/Zig producing scratch binaries) | Language-family pair (`arch.language-family-image-pair`, FG-065) |
| OS distro used as a FROM-parent of downstream runtimes (Debian/Ubuntu/Alpine/Arch) | OS-family pre-builder + public API base (`arch.{alpine,archlinux}-pre-builder` + `image.*-foundation`, FG-079/FG-081) |
| Runtime that a single consumer installs on top of (PHP-FPM + Nextcloud; future: Ruby + Mastodon?) | Runtime-only ecosystem anchor (`arch.<runtime>-pre-builder`, FG-095 pattern) |

**Second-consumer upgrade path**: if a future PHP consumer needs pecl-compiled extensions, promote the runtime-anchor to a language-family pair by adding `builder/php-trixie`. `arch.language-family-image-pair` was never meant to be mandatory — it describes the shape of languages we compile-from-source with, not every language a consumer happens to use.

**Comparable but distinct — the `postgres:18` exemption**: `postgres-slim-trixie` is also a runtime consumed as an ecosystem anchor, but it FROMs `postgres:18` directly via `_UPSTREAM_FROM_RUNTIME_EXEMPTIONS` (no sibling `pre-builder/postgres-slim-trixie` — rebuilding postgres from source was judged not worth the complexity). FG-095's PHP route differs because Nextcloud installs INTO `php:8.3-fpm-trixie` (not AS it), so a thin forge-signed pre-builder is both achievable and useful for fleet-uniform apt-upgrade state.

**Policy for future runtime-only anchors** (Ruby for Mastodon/Redmine? Perl?): one new `images/pre-builder/<runtime>-trixie/` dir following the pre-builder/node-slim-trixie shape. Add to `_PRE_BUILDERS` in `discover-images.sh` + `verify-dockerfile-conformance.py` + `image_from_graph.py`; add `<RUNTIME>_REF` ARG to `_KNOWN_REF_ARGS`; add upstream tag to `_UPSTREAM_ANCHORS` + bump `_EXPECTED` by 1; add build-image.sh on-demand build block + REF resolver. No `builder/<runtime>-trixie` unless a second consumer needs a compile toolchain.

## sid pinning — faster than waiting for backports

When a CVE fix lands in Debian `sid` but has not yet been backported to `trixie`, Forge pulls that specific package from `sid` while the rest of the image stays on `trixie`. Mechanism: `/etc/apt/preferences.d/` pin files committed in `images/<name>/sid-pins/`, enabled during the builder stage.

Policy:
- Pin **only** the vulnerable package, never the whole base
- Every active pin references the CVE it addresses (comment in the pin file)
- Remove the pin as soon as the fix is backported to `trixie` — pins decay silently otherwise
- A pin that references a CVE older than 60 days is a review signal: either the pin is now unnecessary (backport landed) or the pin itself has been superseded by a newer sid version

## Daily rebuild cadence — 03:00 UTC

GitHub Actions cron `0 3 * * *` (`publish-cron.yml`, which starts `build.yml` on `main`) rebuilds every image with `docker buildx build --pull`. Rationale: `--pull` guarantees the FROM reference is re-resolved against the registry, so freshly released base layers propagate within 24h without manual intervention.

Why 03:00 UTC: lowest contention window on GHA shared runners, well after Debian's typical daily FTP sync (~01:00 UTC).

## Two-stage build, `FROM scratch` runtime

Stage 1 (builder) is a conventional `python:3.13-slim-trixie` with `apt`, `curl`, `pip` — anything we need to assemble artifacts.

Stage 2 (runtime) is `FROM scratch`. We `COPY` only:
- Python interpreter + stdlib
- libc, libssl, libm, ld-linux (and whatever else `ldd $(which python3)` enumerates)
- Statically linked tool binaries if any
- Application dependencies installed into `/install`

Consequences we want:
- No shell → no `docker exec` for debugging, but also no shell-based CVE class
- No package manager → no persistent install surface
- **No dpkg database** → grype finds no OS-level CVE candidates in the runtime image because there is no OS package metadata to scan. The only matches are the PyPI packages the consumer installed. This is the point: every grype finding against a Forge image is actionable by the consumer, not noise about a Debian package the consumer never asked for.

The `-slim` variant trades this away: we publish `python:3.13-slim-trixie` after `apt upgrade` with the same scan+sign treatment, for operators who need a shell.

## Attestation triple — grype + syft + cosign

Every published digest ships with three artifacts attached as OCI annotations:

| Artifact | Tool | Format |
|---|---|---|
| CVE scan result | grype | JSON |
| SBOM | syft | CycloneDX JSON |
| Signature | cosign | keyless (GHA OIDC) |

The signature covers the digest; the scan + SBOM are additional attestations.

Verification identity (FG-094): `--certificate-identity-regexp '^https://github\.com/bboortz/forge/\.github/workflows/build\.yml@refs/heads/.*$'`, `--certificate-oidc-issuer https://token.actions.githubusercontent.com`. The identity regex is anchored to the workflow file path — if we move the workflow, we break every downstream verify. Treat the path as a stable public interface. Branch suffix absorbed by the regex: future default-branch flips (SH-029 flipped it to `dev`) no longer break consumers.

## Image set V1

| Image | Status | Shape |
|---|---|---|
| `python3.13` | ship | trixie builder → `FROM scratch` runtime |
| `python3.13-slim` | ship | published as-is after `apt upgrade` |
| `nginx:stable` | roadmap | Debian-based, `FROM scratch` runtime |
| `postgres:18` | roadmap | Debian-based, `FROM scratch` runtime |

Roadmap also tracks: automatic PRs against dependent repos, EU-hosted mirror (Frankfurt), BSI-aligned compliance report export.

## Repo naming — one GHCR repo per variant

*Locked 2026-11-03 (FG-004). Supersedes the earlier "single `python` repo with variant in the tag" scheme shipped under FG-001.*

Each image variant publishes to its **own GHCR repo**, named identically to the `images/<dir>/` directory. The variant lives in the repo name; the tag carries the version (and optionally the architecture).

- `ghcr.io/bboortz/base/python-slim-trixie:0.1`
- `ghcr.io/bboortz/base/python-scratch-trixie:3.14`

Per publish, each variant pushes a 4-tag family pointing at the same digest:

- `:<version>` (primary; manifest list once arm64 lands)
- `:<version>-amd64` (arch-explicit; stays a direct arch digest when arm64 lands)
- `:latest` (floating)
- `:latest-amd64` (floating + arch-explicit)

Arch suffix is `amd64` / `arm64` — matches Docker's `TARGETARCH` value, matches upstream convention. No `linux-` prefix.

Directory-name == repo-name is the single source of truth. `image.yaml` does **not** carry a `repo:` field; scripts derive repo from `basename` of the image dir. If a future image ever needs a non-matching repo name, `image.yaml` can carry an explicit `repo:` override — but prefer renaming the directory instead.

## `:latest` is published — digests are the contract

`:latest` moves daily, so consumers who want reproducibility must pin a specific version tag (`:3.13`) or a digest (`@sha256:...`). We publish `:latest` for the convention-matching consumer who wants "whatever is current" — the README calls out the silent-roll risk explicitly. Date-tagged aliases (`python-slim-trixie:3.13-2026-11-03`) remain a future story — deferred until a consumer explicitly asks for them.

## Beaconry integration (reverse dependency)

Forge is designed to be scanned by [Beaconry](https://github.com/bb-claw/beaconry). When Beaconry's scout reports a finding against a Forge image, the finding should link to Forge's published scan attestation so the operator can see exactly which package version was present at scan time and whether a patched build has since been released. This drives one API constraint: the scan attestation must be fetchable by digest alone, without authentication, from GHCR's public pull endpoint.
