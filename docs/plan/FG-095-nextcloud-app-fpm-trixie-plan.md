# FG-095 — Plan: nextcloud-app-fpm-trixie (atomic pair with pre-builder/php-fpm-trixie)

**Story**: [`docs/stories/FG-095-nextcloud-app-fpm-trixie.md`](../stories/FG-095-nextcloud-app-fpm-trixie.md)
**Status**: ready
**Branch**: `feat/FG-095-nextcloud-app-fpm-trixie`

## Design delta

Two new images land atomically in one PR:

| Image | Tier | FROM | Role |
|---|---|---|---|
| `pre-builder/php-fpm-trixie` | L1 | `php:8.3-fpm-trixie` (literal; drift-guard anchor) | Thin apt-upgrade overlay + ca-certificates + dumb-init. Mirrors `pre-builder/node-slim-trixie` shape exactly. Zero bespoke logic. |
| `nextcloud-app-fpm-trixie` | L4 | `${PHP_FPM_REF}` (default `ghcr.io/bboortz/pre-builder/php-fpm-trixie:latest`) | Installs `ffmpeg libfcgi-bin` via apt; downloads Nextcloud tarball from `download.nextcloud.com/server/releases/nextcloud-${NEXTCLOUD_VERSION}.tar.bz2`; verifies SHA256 against `ARG NEXTCLOUD_SHA256`; extracts to `/var/www/html`; chowns to `www-data`; overlays `php-optimization.ini` + `www.conf` at the canonical PHP paths. Inherits upstream `php:8.3-fpm-trixie`'s ENTRYPOINT (`docker-php-entrypoint`) and CMD (`php-fpm`). |

### Chain depth

```
debian:trixie-slim → php:8.3-fpm-trixie → pre-builder/php-fpm-trixie → nextcloud-app-fpm-trixie
    L0                    L0                        L1                           L4
```

Three hops from a Docker Hub anchor to the consumer-facing runtime. Well under FG-042's 5-hop cap.

### PHP as a runtime-only ecosystem anchor (NOT a language family)

The `arch.language-family-image-pair` invariant (FG-065) requires `<lang>-slim-trixie` + `forge-builder-<lang>-trixie` for every language family in the fleet. **PHP is intentionally excluded** from that invariant. Precedent: Postgres (FG-078-era `postgres-slim-trixie` FROMs `postgres:18` via `_UPSTREAM_FROM_RUNTIME_EXEMPTIONS` with no `builder/postgres-trixie`). Unlike Go/Node/Zig, PHP applications distribute as source files — no compile step in the Forge sense. Nextcloud's build-time needs are satisfied by whatever `php:8.3-fpm-trixie` already ships. The second-PHP-consumer rule: if a future PHP image needs pecl-compiled extensions, a `builder/php-trixie` is added then — not pre-emptively today.

This distinction is **documented in `memory/design-decisions.md`** under a new "runtime-only ecosystem anchors" sub-section so a future reader doesn't try to retro-apply the language-family-pair invariant.

### Nextcloud version strategy

Three ARGs in the runtime Dockerfile:

- `ARG NEXTCLOUD_MAJOR=35` — committed; bumping major is a dedicated follow-up FG (gated by "wait for `36.0.3`" per operator policy).
- `ARG NEXTCLOUD_VERSION=""` — empty default; **resolved inside the Dockerfile's RUN layer** (no per-image `build.sh` wrapper, matching the `github-runner-noble` `RUNNER_VERSION` pattern — FG-051's `build.ref-latest-release` convention). The RUN step `curl`s `https://download.nextcloud.com/server/releases/` (directory listing), filters `nextcloud-35\.(\d+)\.(\d+)\.tar\.bz2`, picks max `(minor, patch)`, refuses if `minor == 0 && patch < 3`.
- `ARG NEXTCLOUD_SHA256=""` — empty default; same RUN step fetches the official `.sha256` next to the resolved tarball. No committed hash → no rot on every patch release.

Single RUN layer: `curl` listing → resolve → `curl` tarball + `.sha256` → `sha256sum -c` verify → `tar xjf` extract → `chown -R www-data:www-data /var/www/html` → cleanup. Keeps the layer minimal.

### Config-overlay choice: baked in, not mounted

Homelab's `php-optimization.ini` + `www.conf` are **baked into the image** at `/usr/local/etc/php/conf.d/php-optimization.ini` + `/usr/local/etc/php-fpm.d/www.conf` (the canonical upstream paths). Rationale: these two files are functionally part of the deployment contract (memory limits, FPM worker counts, `/ping` endpoint config) and should ship with the image for cosign-verifiability. Operators who need to tune can still volume-mount overrides into `/usr/local/etc/php/conf.d/` — Docker overlay semantics give the mount priority.

The paired homelab PR will **delete** homelab's local copies of these files (they move into Forge) OR keep homelab's copies and bind-mount them for operator-authored overrides. Plan doc for the homelab PR decides.

### L0.1 source inventory

New entry in `scripts/_upstream_sources.py`:

```python
"download.nextcloud.com/server/releases": ["nextcloud-app-fpm-trixie"],
```

Matches the `ziglang.org/download` precedent (external tarball host, SHA256-pinned).

### Scripts touched (seven of them)

| Script | Change |
|---|---|
| `scripts/verify-no-upstream-drift.sh` | `_UPSTREAM_ANCHORS` += `'php:8\.3-fpm-trixie'`; `_EXPECTED` 8 → 9. |
| `scripts/verify-dockerfile-conformance.py` | `_PRE_BUILDERS` += `pre-builder/php-fpm-trixie`; `_KNOWN_REF_ARGS` += `PHP_FPM_REF`; `_UPSTREAM_ALLOWLIST` += `php:8.3-fpm-trixie`. |
| `scripts/discover-images.sh` | `_PRE_BUILDERS` += `pre-builder/php-fpm-trixie`. |
| `scripts/image_from_graph.py` | `_PRE_BUILDERS` += entry; `_UPSTREAM_ANCHORS` += `php:8.3-fpm-trixie` with a `UP_PHP_FPM` id + `php:8.3-fpm-trixie<br/>docker.io` label. |
| `scripts/_upstream_sources.py` | New `download.nextcloud.com/server/releases` entry. |
| `.github/workflows/build.yml` | No matrix edits — `discover-images.sh pre-builders` picks up the new entry automatically; L4 derivative is auto-discovered. |
| `.github/workflows/ci.yml` | Same — discovery is matrix-driven. |

## Alternatives rejected

- **Two sequential stories (FG-A pre-builder, FG-B app)** — twice the PR + release overhead for no net safety; the pre-builder has zero consumers until the app lands anyway. Rejected per the user's "atomic pair" scope answer.
- **Keep Alpine** (`pre-builder/php-fpm-alpine` + `nextcloud-app-fpm-alpine`) — second Alpine family exception on top of FG-079/FG-080's precedent. Preserves ~250 MB per image but drifts from Forge default (Debian trixie + NVD/Debian Security Tracker coverage). Rejected per the user's "Debian trixie" scope answer.
- **`FROM nextcloud:35-fpm-trixie` with overlay** — parasitic on Docker Hub's official Nextcloud image. Would need a new `_UPSTREAM_FROM_RUNTIME_EXEMPTIONS` entry mirroring `postgres-slim-trixie`. Defeats the from-source forge pitch for Nextcloud + means we couldn't float the patch version within the major without upstream republishing. Rejected per the user's "tarball + SHA256 pin" scope answer.
- **Language-family pair** (`pre-builder/php-fpm-trixie` + `builder/php-trixie`) — ships `builder/php-trixie` with zero consumers and no current need. Can be added as a follow-up FG if a second PHP consumer needs pecl-compiled extensions. Rejected (premature).
- **Hard-coded Nextcloud version in Dockerfile** — makes every Nextcloud patch release a dedicated FG. Rejected in favour of the daily-cron-resolved float-within-major pattern (matches FG-078 + FG-013 `build.ref-latest-release`).
- **PGP tarball verification in V1** — requires committing Nextcloud's signing public key + rotating it when they rotate theirs. Deferred; SHA256 pin is V1.
- **`--no-install-recommends ffmpeg`** — manual trimming of ffmpeg's transitive deps would save ~100 MB but risks breaking Nextcloud's preview generator. V1 ships the full ffmpeg (matches current Alpine behaviour); size optimization is a future FG.

## Breaking changes

**None on the Forge side** (new images). On the homelab side the paired PR is a clean cutover:
- Compose flips from `build: ./app` to `image: ghcr.io/bboortz/nextcloud-app-fpm-trixie:35`.
- `docker/nextcloud/app/Dockerfile` deleted.
- `docker/nextcloud/app/php-optimization.ini` + `www.conf` either deleted (baked into forge image — preferred) OR kept + bind-mounted (operator-tunable overrides).

## Merge plan

Full `memory/workflow.md § Blocking gates`. The new `verify-no-upstream-drift` `_EXPECTED` bump makes this a two-change-at-once edit; the FG-095 acceptance test §5 verifies the count has moved correctly.

## Rollout plan

1. PR → dev (auto-merge on green CI).
2. `ci-release.yml` → main (auto-merge per FG-087).
3. `build.yml` daily cron (or manual `workflow_dispatch -f images=pre-builder/php-fpm-trixie,nextcloud-app-fpm-trixie` for immediate publish): publish-pre-builders tier picks up `pre-builder/php-fpm-trixie` first; derivatives tier picks up `nextcloud-app-fpm-trixie` after.
4. Verify both tags via `docker manifest inspect ghcr.io/bboortz/pre-builder/php-fpm-trixie:latest` + `ghcr.io/bboortz/nextcloud-app-fpm-trixie:35`.
5. Verify cosign identity: `cosign verify --certificate-identity-regexp '^https://github\.com/bboortz/forge/\.github/workflows/build\.yml@refs/heads/.*$' --certificate-oidc-issuer https://token.actions.githubusercontent.com ghcr.io/bboortz/nextcloud-app-fpm-trixie:35`.
6. Paired homelab PR: delete `docker/nextcloud/app/Dockerfile`, flip compose to the new image, deploy to prod.

## Shipping evidence

Filled at pre-ship audit (step 6a). All rows ✅ before merge.

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: pre-builder image dir exists + shape | `tests/acceptance/test_FG_095_nextcloud-app-fpm-trixie.sh:§1` | ✅ |
| Scenario: nextcloud image dir exists + shape | `tests/acceptance/test_FG_095_nextcloud-app-fpm-trixie.sh:§2` | ✅ |
| Scenario: L0.1 source inventory registered | `tests/acceptance/test_FG_095_nextcloud-app-fpm-trixie.sh:§3` | ✅ |
| Scenario: both images build + smokes pass (13 total) | `tests/acceptance/test_FG_095_nextcloud-app-fpm-trixie.sh:§4` | ✅ |
| Scenario: Nextcloud version `>= 35.0.3` | `images/nextcloud-app-fpm-trixie/tests/smoke_nextcloud_version.sh` | ✅ (35.0.3 resolved locally) |
| Scenario: FastCGI `/ping` responds `pong` | `images/nextcloud-app-fpm-trixie/tests/smoke_fpm_ping.sh` | ✅ |
| Scenario: ffmpeg + cgi-fcgi present | `images/nextcloud-app-fpm-trixie/tests/smoke_media_tools.sh` | ✅ |
| Scenario: php-optimization.ini + www.conf overlaid | `images/nextcloud-app-fpm-trixie/tests/smoke_php_configs.sh` | ✅ |
| Scenario: Nextcloud tree + www-data ownership | `images/nextcloud-app-fpm-trixie/tests/smoke_nextcloud_tree.sh` | ✅ |
| Scenario: upstream-drift count 8 → 9 | `tests/acceptance/test_FG_095_nextcloud-app-fpm-trixie.sh:§5` | ✅ |
| Scenario: dep graph shows both new nodes + L0.1 edge | `tests/acceptance/test_FG_095_nextcloud-app-fpm-trixie.sh:§6` | ✅ |
| Scenario: CAPs documented + traceability + source-inventory | `tests/acceptance/test_FG_095_nextcloud-app-fpm-trixie.sh:§7` | ✅ |
| Scenario: homelab PR can delete `docker/nextcloud/app/` | paired homelab PR | ⚠️ (post-rollout) |
| CAP `arch.php-fpm-pre-builder` | acceptance test §7 + `docs/specs/CAPABILITIES.md#archphp-fpm-pre-builder` | ✅ |
| CAP `image.php-fpm-foundation` | 8 smokes in `images/pre-builder/php-fpm-trixie/tests/` + CAPABILITIES | ✅ |
| CAP `image.nextcloud-app-fpm` | 5 smokes in `images/nextcloud-app-fpm-trixie/tests/` + CAPABILITIES | ✅ |
| CAP `arch.verify-no-upstream-drift` extension | acceptance test §5 + `scripts/verify-no-upstream-drift.sh` `_EXPECTED=9` | ✅ |
| Scan baselines captured (9 CRITICALs pre-builder; 15 CRITICALs nextcloud-app) | `images/*/scan-baseline.json` | ✅ |
| `make test-fast` green | 15 gates pass | ✅ |

### Pre-ship audit — three lenses

**Gherkin coverage**: every Scenario in the story has a test pointer above. ✅

**Build/scan/verify symmetry**:
- `pre-builder/php-fpm-trixie` — built locally (`forge-local/pre-builder/php-fpm-trixie:latest`), scanned (9 CRITICALs, all Debian trixie curl/libcurl + glibc backlog — identical to the `pre-builder/node-slim-trixie` profile), scan baseline captured; verify is CI-time (cosign-keyless via GHA OIDC). ✅
- `nextcloud-app-fpm-trixie` — built locally (`forge-local/nextcloud-app-fpm-trixie:35`), scanned (15 CRITICALs — the 9 trixie backlog + 6 ffmpeg/Nextcloud-ecosystem CVEs — see `images/nextcloud-app-fpm-trixie/scan-baseline.json`), scan baseline captured; verify is CI-time. ✅

**Self-consistency**: FG-095 applies its own conventions — the story names PHP as a runtime-only ecosystem anchor; the Dockerfile confirms it (pre-builder FROMs upstream literally; no `builder/php-trixie` ships); `memory/design-decisions.md` documents the shape for future adopters; `_EXPECTED` bump matches the new pre-builder exactly once. ✅

No ⚠️/❌ rows except the post-rollout homelab PR (scheduled after FG-095 publishes).
