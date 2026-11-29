# FG-096 — Plan: nextcloud-app-fpm-alpine (direct-FROM-upstream + apk-upgrade overlay)

**Story**: [`docs/stories/FG-096-nextcloud-app-fpm-alpine.md`](../stories/FG-096-nextcloud-app-fpm-alpine.md)
**Status**: ready
**Branch**: `feat/FG-096-nextcloud-app-fpm-alpine`

## Design delta

New L4 image `nextcloud-app-fpm-alpine` that applies a thin forge-signed overlay on top of the upstream `docker.io/library/nextcloud:35-fpm-alpine` image. Mirrors the `postgres-slim-trixie: FROM postgres:18` precedent (`_UPSTREAM_FROM_RUNTIME_EXEMPTIONS`) + makes the pattern an explicit architectural CAP (`arch.parasitic-upstream-runtime`).

Dockerfile (byte-close to homelab's current `docker/nextcloud/app/Dockerfile`, which was the target shape all along):

```dockerfile
# syntax=docker/dockerfile:1.7
FROM nextcloud:35-fpm-alpine

ARG GIT_SHA=unknown
ARG BUILD_TIMESTAMP=unknown

LABEL org.opencontainers.image.source="https://github.com/bboortz/forge"
LABEL org.opencontainers.image.licenses="AGPL-3.0-or-later"
LABEL org.opencontainers.image.description="Nextcloud 35 FPM (Alpine) with forge daily apk-upgrade overlay + ffmpeg + fcgi + homelab's php-optimization.ini + www.conf baked in. Direct-FROM-upstream; forge-signed."
LABEL org.opencontainers.image.revision="${GIT_SHA}"
LABEL org.opencontainers.image.created="${BUILD_TIMESTAMP}"

# hadolint ignore=DL3018
RUN apk update \
 && apk upgrade --no-cache \
 && apk add --no-cache ffmpeg fcgi

COPY --chown=root:root php-optimization.ini /usr/local/etc/php/conf.d/php-optimization.ini
COPY --chown=root:root www.conf             /usr/local/etc/php-fpm.d/www.conf

# ENTRYPOINT + CMD inherited from upstream (/entrypoint.sh + php-fpm).
```

### Chain depth

```
nextcloud:35-fpm-alpine → nextcloud-app-fpm-alpine
       L0                           L4
```

One hop. No forge-internal base; no pre-builder, builder, or base dependency. Matches `postgres-slim-trixie` exactly.

### Tag publishing shape

- Primary: `ghcr.io/bboortz/nextcloud-app-fpm-alpine:35` (floating within Nextcloud major; daily cron re-resolves)
- Floating: `ghcr.io/bboortz/nextcloud-app-fpm-alpine:latest`
- No `:35-fpm-alpine` tag (chose not to mirror upstream's tag name — adds discoverability for minimal gain; operator grepping finds the image via `:35`).

### Scripts touched (two edits total — tiny surface)

| Script | Change |
|---|---|
| `scripts/verify-dockerfile-conformance.py` | Add `nextcloud:35-fpm-alpine` to `_UPSTREAM_ALLOWLIST`; add `nextcloud-app-fpm-alpine: nextcloud:35-fpm-alpine` to `_UPSTREAM_FROM_RUNTIME_EXEMPTIONS`. |
| `scripts/image_from_graph.py` | Add `nextcloud:35-fpm-alpine` to `_UPSTREAM_ANCHORS` set + `_UPSTREAM_NODE_IDS` dict (id `UP_NEXTCLOUD_FPM_ALPINE`). |

**Explicitly NOT edited** (vs FG-095's 7-file script update):
- `scripts/verify-no-upstream-drift.sh` — `_EXPECTED` stays at 9. The drift guard counts pre-builder anchors; this is a runtime exemption, not an anchor.
- `scripts/discover-images.sh` — pre-builder list unchanged. New image is auto-discovered as a flat L4.
- `scripts/_upstream_sources.py` — no L0.1 source (we don't `curl` or `git clone` anything; we FROM a Docker Hub image).
- `scripts/build-image.sh` — no new `*_REF` resolver. Dockerfile has no ARG-indirected FROM.

### Image dir file inventory

```
images/nextcloud-app-fpm-alpine/
├── Dockerfile
├── image.yaml                 # tag: "35", repo: nextcloud-app-fpm-alpine, platforms: [linux/amd64]
├── PROMISES.yaml              # image: nextcloud-app-fpm-alpine, version: "0.1", 8 promises
├── scan-baseline.json         # populated after `make scan-baseline-update`
├── sid-pins/.gitkeep          # no sid pins possible on Alpine; placeholder keeps dir shape consistent
├── php-optimization.ini       # verbatim copy of homelab's (+ FG-095's)
├── www.conf                   # verbatim copy of homelab's (+ FG-095's)
└── tests/
    ├── smoke_apk_upgraded.sh          # verify apk db consistent + upgrade applied
    ├── smoke_entrypoint_present.sh    # /entrypoint.sh is executable
    ├── smoke_has_shell.sh             # /bin/sh (busybox ash) present
    ├── smoke_media_tools.sh           # ffmpeg + cgi-fcgi executable
    ├── smoke_nextcloud_src_present.sh # /usr/src/nextcloud/version.php readable
    ├── smoke_nextcloud_version.sh     # version.php declares 35.x.y (y>=0, no .0.3 gate — upstream chose the pin)
    ├── smoke_php_configs.sh           # homelab configs overlaid at canonical paths
    └── smoke_size.sh                  # image size ≤ upstream × 1.1
```

### CAPs + memory + INDEX edits

- **`docs/specs/CAPABILITIES.md`**:
  - NEW `image.nextcloud-app-fpm-alpine` section
  - NEW `arch.parasitic-upstream-runtime` section (names both `postgres-slim-trixie` + `nextcloud-app-fpm-alpine` as current members)
  - EXT `image.nextcloud-app-fpm` gains a one-line `**Also see**: image.nextcloud-app-fpm-alpine` cross-reference
- **`memory/design-decisions.md § "Base distribution — Debian trixie (not Wolfi, not Alpine)"`**: extend the existing Alpine exception subsection with a Nextcloud paragraph noting this is the second Alpine case-by-case exception (after FG-079/FG-080 Alpine OS family for rigctld/nginx-scratch-alpine) — distinct because it's an application-runtime direct-FROM-upstream, not a from-scratch forge build on Alpine.
- **`docs/stories/INDEX.md`**: FG-096 row.

### What FG-096 does NOT do

- Retire `nextcloud-app-fpm-trixie` or `pre-builder/php-fpm-trixie`. Both stay (user decision). The trixie image has zero consumers today but remains published as a sibling for any future greenfield-from-tarball use.
- Ship a new entrypoint. Upstream's `/entrypoint.sh` covers staging + `occ upgrade` + `maintenance:install` + `*_FILE` expansion + `NEXTCLOUD_UPDATE=1`. We trust it verbatim.
- Install 29 PHP extensions via apt/apk. Upstream's image already ships 58 PHP modules (verified: `docker run … nextcloud:35-fpm-alpine php -m | wc -l`).
- Resolve the Nextcloud version at build time. Upstream pins it.

## Alternatives rejected

- **Mirror via `images/mirror/nextcloud-35-fpm-alpine/`** (zero-mod passthrough per FG-066) — the `mirror/` tier is for COPY-from helpers (syft), not FROM-parent runtimes. Rule 10 forbids `RUN` in mirror images, which breaks the apk-upgrade overlay. Wrong tier.
- **Retire FG-095's trixie image** — user said keep both. Trixie's `pre-builder/php-fpm-trixie` also stays as reserved infra.
- **Use `pre-builder/alpine-3` from FG-079 instead of `nextcloud:35-fpm-alpine`** — would mean rebuilding Nextcloud + 34 PHP extensions + the full upstream entrypoint on top of forge's Alpine pre-builder. That's the same ~500-line maintenance liability FG-096 is pivoting AWAY from. Wrong direction.
- **Add forge-standard ops tooling** (`tzdata`, `curl`, `bash`) on top — drifts from homelab's current byte-identical shape; adds ~5-10 MB per image for zero demonstrated need.
- **Install `tzdata` to support timezone-sensitive Nextcloud previews** — upstream already handles `TZ` env var via libc; no new apk package needed.
- **Multi-tag strategy with `:35-fpm-alpine` matching upstream's tag** — discoverability win is marginal; keeping two tags in sync adds a small daily publish failure mode.
- **Preemptively write smoke tests for the entrypoint behaviour** — upstream's entrypoint is their responsibility; forge CI validates OUR overlay (apk upgrade + ffmpeg + fcgi + configs), not upstream's semantics. Homelab's `make deploy-nextcloud-upgrade` is the integration gate.

## Breaking changes

**None on the Forge side** (new image, new GHCR repo). On the homelab side the paired PR is a clean cutover:
- Compose flips from `build: ./app` + `image: nextcloud-app:latest` to `image: ghcr.io/bboortz/nextcloud-app-fpm-alpine:35`.
- `docker/nextcloud/app/Dockerfile` deleted.
- `docker/nextcloud/app/php-optimization.ini` + `www.conf` either deleted (baked into forge image — preferred) OR kept + bind-mounted (operator-tunable overrides).

## Merge plan

Full `memory/workflow.md § Blocking gates`. Smoke tests exercise the actual built image; scan baseline captured before PR.

## Rollout plan

1. PR → dev (auto-merge on green CI).
2. Chore(FG-096: shipped) flip after merge.
3. `ci-release.yml` → main (with the VERSION bump pattern established by FG-095).
4. `build.yml workflow_dispatch -f images=nextcloud-app-fpm-alpine` for immediate publish (don't wait for the next 03:00 UTC cron).
5. Verify tags: `docker manifest inspect ghcr.io/bboortz/nextcloud-app-fpm-alpine:35` + `:latest`.
6. Verify cosign: `cosign verify --certificate-identity-regexp '…@refs/heads/.*' …`.
7. Reply on the homelab handoff doc with the FG-096 commit SHA + published tag.
8. Paired homelab PR: delete `docker/nextcloud/app/`, flip compose to the new image, deploy to prod.

## Shipping evidence

Filled at pre-ship audit (step 6a). All rows ✅ before merge.

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: image dir has standard forge shape | `tests/acceptance/test_FG_096_nextcloud-app-fpm-alpine.sh:§1` | ✅ |
| Scenario: _UPSTREAM_FROM_RUNTIME_EXEMPTIONS + _UPSTREAM_ALLOWLIST edits present | `tests/acceptance/test_FG_096_nextcloud-app-fpm-alpine.sh:§2` | ✅ |
| Scenario: verify-no-upstream-drift _EXPECTED=9 unchanged | `tests/acceptance/test_FG_096_nextcloud-app-fpm-alpine.sh:§3` | ✅ |
| Scenario: image builds + 8 smokes pass | `tests/acceptance/test_FG_096_nextcloud-app-fpm-alpine.sh:§4` | ✅ |
| Scenario: /entrypoint.sh + /usr/src/nextcloud/version.php present | `images/nextcloud-app-fpm-alpine/tests/smoke_entrypoint_present.sh` + `smoke_nextcloud_src_present.sh` | ✅ |
| Scenario: homelab PHP configs overlaid | `images/nextcloud-app-fpm-alpine/tests/smoke_php_configs.sh` | ✅ |
| Scenario: ffmpeg + cgi-fcgi present | `images/nextcloud-app-fpm-alpine/tests/smoke_media_tools.sh` | ✅ |
| Scenario: dep graph edges present | `tests/acceptance/test_FG_096_nextcloud-app-fpm-alpine.sh:§6` | ✅ |
| Scenario: CAPs registered + traceability green | `tests/acceptance/test_FG_096_nextcloud-app-fpm-alpine.sh:§7` | ✅ |
| Scenario: homelab PR can delete docker/nextcloud/app/ | paired homelab PR | ⚠️ (post-rollout) |
| Scenario: cosign verify green | post-publish | ⚠️ (post-rollout) |
| CAP `image.nextcloud-app-fpm-alpine` | acceptance + CAPABILITIES.md | ✅ |
| CAP `arch.parasitic-upstream-runtime` | acceptance + CAPABILITIES.md | ✅ |
| CAP `image.nextcloud-app-fpm` xref present | acceptance + CAPABILITIES.md | ✅ |
| `make test-fast` green | 15 gates pass | ✅ |
| Local build + scan + 6 CRITICALs captured in baseline | `images/nextcloud-app-fpm-alpine/scan-baseline.json` | ✅ |

### Pre-ship audit — three lenses

**Gherkin coverage**: every Scenario has a test pointer (to be filled after implementation).

**Build/scan/verify symmetry**: image builds locally; scan-baseline captured; cosign verify is CI-time (keyless via GHA OIDC).

**Self-consistency**: FG-096 applies its own conventions — runtime-exemption pattern mirrors `postgres-slim-trixie`; `arch.parasitic-upstream-runtime` CAP names the existing postgres case + the new nextcloud case; FG-095's sibling image is left unretired per the user's keep-both decision.
