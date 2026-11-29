---
id: FG-095
slug: nextcloud-app-fpm-trixie
status: shipped
owner: bboortz
created: 2026-11-29
---

# FG-095 — Forge builds the Nextcloud FPM app so homelab drops its local Dockerfile

Homelab currently maintains `docker/nextcloud/app/Dockerfile` (`FROM nextcloud:35-fpm-alpine` + `apk add ffmpeg fcgi` + two custom PHP configs). FG-095 moves that build into Forge: a forge-signed `ghcr.io/bboortz/nextcloud-app-fpm-trixie:35` image that homelab consumes with a one-liner `image:` in compose — no local Dockerfile, no local build-at-deploy, daily-cron CVE-patch cadence, cosign-verifiable identity.

To make that image land cleanly without re-opening the FG-042 single-upstream-consumer rule, FG-095 ships as an **atomic pair**: a new `pre-builder/php-fpm-trixie` (L1 — `php:8.3-fpm-trixie` + apt-upgrade + ca-certs + dumb-init) plus its first consumer `nextcloud-app-fpm-trixie` (L4). This matches the FG-079/FG-080 "atomic pair for new runtime anchor" precedent. PHP joins Forge as a **runtime-only ecosystem anchor** (like Postgres), NOT a language family — no `builder/php-trixie` is created. The `arch.language-family-image-pair` invariant does not fire because we don't intend other forge images to compile PHP extensions FROM a shared toolchain; if that assumption ever fails (second PHP consumer needs pecl), a `builder/php-trixie` is added then.

Best outcome: after FG-095 ships + the paired homelab PR lands, `homelab/docker/nextcloud/app/` is deleted (keeping only the homelab-specific `php-optimization.ini` + `www.conf` mounted as volumes for operator-tunable overrides, OR baked into the forge image — plan doc decides).

## 9 canonical answers

1. **Who** — Homelab operator running Nextcloud (gains daily-cron patches + cosign-verify); Forge maintainers (two more images to maintain — one L1 pre-builder + one L4 runtime; opens the PHP ecosystem).
2. **When** — Fires every time a new Nextcloud patch release ships (upstream pushes `.0.N+1` within the current major) OR a PHP CVE lands (fixed by the daily-cron apt-upgrade in `pre-builder/php-fpm-trixie`). Today: homelab operator rebuilds manually on each Nextcloud bump. Post-FG-095: Forge's daily cron handles it; operator just re-pulls `:35`.
3. **What success looks like** —
   - `images/pre-builder/php-fpm-trixie/` + `images/nextcloud-app-fpm-trixie/` exist with Dockerfile, image.yaml, PROMISES.yaml, scan-baseline.json, sid-pins/, tests/.
   - `ghcr.io/bboortz/pre-builder/php-fpm-trixie:latest` and `ghcr.io/bboortz/nextcloud-app-fpm-trixie:35` published daily by main-cron.
   - Homelab's `docker-compose.yml.j2` reads `image: ghcr.io/bboortz/nextcloud-app-fpm-trixie:{{ nextcloud_app_image_tag | default('35') }}`; `docker/nextcloud/app/Dockerfile` is deleted.
   - Smoke tests prove the image: (a) serves FastCGI on `:9000`, (b) responds `pong` on `/ping`, (c) ships Nextcloud `35.x.y` source with `y >= 3`, (d) has `ffmpeg` + `cgi-fcgi` executables, (e) carries the homelab-authored `php-optimization.ini` + `www.conf` at their canonical PHP paths.
   - Published digest is cosign-verifiable against the FG-094 regex identity.
4. **Urgency** — Quality-of-life for homelab + modest supply-chain upgrade. Moderate: Alpine → Debian trixie switches scanner coverage from Alpine SecDB to NVD + Debian Security Tracker (the forge pitch) and brings Nextcloud into the daily cron. No CVE pressure today.
5. **Happy path** —
   1. Scaffold `images/pre-builder/php-fpm-trixie/` as a thin apt-upgrade overlay over `php:8.3-fpm-trixie` (ca-certs + dumb-init, mirrors `pre-builder/node-slim-trixie`).
   2. Scaffold `images/nextcloud-app-fpm-trixie/` FROMing `${PHP_FPM_REF}`: install `ffmpeg libfcgi-bin` via apt, download Nextcloud tarball by `ARG NEXTCLOUD_VERSION` + verify by `ARG NEXTCLOUD_SHA256` (both empty-default; `build.sh` resolves at build time — pattern per FG-078/FG-084), overlay `php-optimization.ini` + `www.conf` at the canonical PHP paths.
   3. Register the L0.1 Nextcloud release tarball URL in `scripts/_upstream_sources.py` (`download.nextcloud.com/server/releases` → `[nextcloud-app-fpm-trixie]`).
   4. Red test (`tests/acceptance/test_FG_095_nextcloud-app-fpm-trixie.sh`): both images build, L1 smoke passes, L4 smokes pass (fastcgi ping, ffmpeg present, cgi-fcgi present, Nextcloud version present, custom configs overlaid).
   5. Update invariant scripts: `verify-no-upstream-drift.sh` adds `php:8.3-fpm-trixie` to `_UPSTREAM_ANCHORS` + bumps `_EXPECTED` 8 → 9; `verify-dockerfile-conformance.py` adds `pre-builder/php-fpm-trixie` to `_PRE_BUILDERS` + `PHP_FPM_REF` to `_KNOWN_REF_ARGS` + `php:8.3-fpm-trixie` to `_UPSTREAM_ALLOWLIST`; `discover-images.sh` adds `pre-builder/php-fpm-trixie` to `_PRE_BUILDERS`; `image_from_graph.py` adds both.
   6. Register CAPs in `docs/specs/CAPABILITIES.md` with bidirectional links; `make check-docs` + `make test-fast` green.
   7. `make build + scan` locally; commit scan baselines; verify smoke tests pass against local digests.
   8. PR → dev → merge → release → build.yml publishes both tags.
   9. Paired homelab PR: delete `docker/nextcloud/app/Dockerfile`, flip compose to the new image, re-deploy.
6. **Edge cases / failure modes** —
   - **Nextcloud major-version guard**: upstream releases `36.0.0` tomorrow — our daily cron must NOT silently adopt it. Enforced by `ARG NEXTCLOUD_MAJOR=35` committed in Dockerfile; `build.sh`'s version resolver looks up the latest `35.x.y` only and refuses `36.*`. Bumping major is a dedicated follow-up FG.
   - **"Never the `.0.0` release"**: resolver refuses `35.0.0`, `35.0.1`, `35.0.2` — minimum `.0.3` per the user-stated policy. Encoded as a check in `build.sh`. Protects against upstream regression windows.
   - **download.nextcloud.com reachability**: if the Nextcloud release server is down at cron time, that day's build fails gracefully; last-published `:35` digest stays fetchable on GHCR.
   - **Tarball integrity**: official Nextcloud publishes `.sha256` + `.asc` next to every tarball. We consume `.sha256` (SHA256 pin via `ARG NEXTCLOUD_SHA256`); PGP verification against Nextcloud's signing key is deferred (future FG — requires committing the public key + managing rotation).
   - **Alpine → Debian size delta**: runtime grows from ~430 MB (Alpine) to ~680 MB (Debian trixie + ffmpeg). Accepted trade-off per Forge default (FG-051); `smoke_size.sh` ceiling set relative to `php:8.3-fpm-trixie × 1.5` to cover the Nextcloud + ffmpeg footprint.
   - **apt ffmpeg transitive deps**: Debian's `ffmpeg` pulls hundreds of MB of multimedia libraries. Not minimized in V1 — matches the Alpine behaviour of simply `apk add ffmpeg`. Future FG may `apt install --no-install-recommends ffmpeg` + manual trimming if size becomes painful.
   - **PHP-FPM uid mismatch**: upstream `php:8.3-fpm-trixie` runs `www-data` uid 33; homelab's `www.conf` keeps `user = www-data`. No override needed at image level.
   - **Config overlay vs mount**: homelab's two PHP configs can be baked in (overlay at image build) or kept as volume mounts. Plan doc picks baked-in — operator-tunable overrides via volume mount still work (later `COPY` wins, but the `conf.d/` directory accepts additional files at runtime).
7. **Out of scope** —
   - A `nextcloud-app-fpm-scratch-trixie` variant (PHP-FPM needs a writable filesystem + extensive dynamic linking; scratch is a bad fit).
   - A `builder/php-trixie` L2 toolchain (no second PHP consumer today — PHP joins as a runtime-only anchor; L2 added if/when a second PHP consumer needs it).
   - PGP verification of Nextcloud tarballs (deferred — requires signing-key management; SHA256 pin is V1).
   - Nextcloud 36 adoption (dedicated follow-up FG after `36.0.3` ships).
   - Data migration tooling between Nextcloud majors (lives in homelab, not forge).
   - Reverse-proxy sidecar (homelab already runs `nginx-scratch-trixie` as the `web` service).
   - `occ` maintenance-mode wrappers / cron entries (homelab's compose + systemd handle those).
   - Deleting homelab's `docker/nextcloud/app/` — paired homelab PR, after FG-095 publishes.
8. **How we know it's done** — see Gherkin + `tests/acceptance/test_FG_095_nextcloud-app-fpm-trixie.sh`. Both published tags resolve on GHCR. Homelab's smoke (manual: log in to Nextcloud, upload + download a file, check Settings → Overview shows no PHP-config warnings) works end-to-end after the paired migration.
9. **Capabilities delivered or extended** —
   - NEW `arch.php-fpm-pre-builder` — PHP joins Forge as a runtime-only ecosystem anchor; `pre-builder/php-fpm-trixie` is the single forge-rooted consumer of `php:8.3-fpm-trixie`. Distinct from `arch.language-family-image-pair` (no `builder/php-trixie`).
   - NEW `image.php-fpm-foundation` — `pre-builder/php-fpm-trixie` as apt-upgraded PHP 8.3-FPM slim base with ca-certs + dumb-init, consumable by any future PHP-FPM runtime.
   - NEW `image.nextcloud-app-fpm` — forge-signed Nextcloud FPM runtime; serves FastCGI on `:9000`; `/ping` responds `pong`; ffmpeg + cgi-fcgi available; daily-cron patched; cosign-verifiable.
   - EXT `arch.verify-no-upstream-drift` — `_EXPECTED` bumped 8 → 9; `_UPSTREAM_ANCHORS` adds `php:8\.3-fpm-trixie`.
   - EXT `arch.base-tier-public-api` — one more homelab consumer migrated off Docker Hub Alpine onto a forge-rooted Debian chain.
   - EXT `verify.consumer-cmd` — one more image verifiable via the FG-094 regex identity.

## Gherkin acceptance

```
Scenario: pre-builder/php-fpm-trixie image dir has the standard forge shape
  Given FG-095 has shipped
  When I ls images/pre-builder/php-fpm-trixie/
  Then I see Dockerfile, image.yaml, PROMISES.yaml, scan-baseline.json, sid-pins/, tests/
   And images/pre-builder/php-fpm-trixie/Dockerfile FROMs php:8.3-fpm-trixie literally
   And it apt-upgrades + installs ca-certificates + dumb-init

Scenario: nextcloud-app-fpm-trixie image dir has the standard forge shape
  Given FG-095 has shipped
  When I ls images/nextcloud-app-fpm-trixie/
  Then I see Dockerfile, image.yaml, PROMISES.yaml, scan-baseline.json, sid-pins/, tests/, build.sh
   And images/nextcloud-app-fpm-trixie/Dockerfile FROMs ${PHP_FPM_REF} (the forge pre-builder)
   And image.yaml declares depends_on: pre-builder/php-fpm-trixie

Scenario: both images build + smokes pass
  Given FG-095 has shipped
  When I run `bash scripts/build-image.sh pre-builder/php-fpm-trixie`
   And `bash scripts/build-image.sh nextcloud-app-fpm-trixie`
  Then both images are built
   And every smoke test under each images/<name>/tests/ exits 0

Scenario: Nextcloud application files are present with the pinned major
  Given FG-095 has shipped + nextcloud-app-fpm-trixie built
  When I `docker run --rm --entrypoint sh forge-local/nextcloud-app-fpm-trixie:latest -c 'grep OC_VersionString /var/www/html/version.php'`
  Then the output starts with "35."
   And the third version component is >= 3

Scenario: FastCGI ping endpoint responds
  Given FG-095 has shipped + nextcloud-app-fpm-trixie built
  When I `docker run -d -p 0:9000` the image and `cgi-fcgi -bind -connect 127.0.0.1:$HOST_PORT /ping`
  Then the response contains "pong"

Scenario: ffmpeg + cgi-fcgi are present (Debian replacements for alpine ffmpeg + fcgi)
  Given FG-095 has shipped + nextcloud-app-fpm-trixie built
  When I `docker run --rm --entrypoint ffmpeg forge-local/nextcloud-app-fpm-trixie:latest -version`
  Then exit code is 0
   And `docker run --rm --entrypoint cgi-fcgi forge-local/nextcloud-app-fpm-trixie:latest -V` exits 0

Scenario: homelab's two PHP customizations are present at the canonical paths
  Given FG-095 has shipped + nextcloud-app-fpm-trixie built
  When I inspect the image contents
  Then /usr/local/etc/php/conf.d/php-optimization.ini is present with apc.shm_size=1G
   And /usr/local/etc/php-fpm.d/www.conf is present with "listen = 9000"
   And www.conf declares ping.path = /ping + ping.response = pong

Scenario: upstream-drift invariant updated
  Given FG-095 has shipped
  When I run bash scripts/verify-no-upstream-drift.sh
  Then it passes
   And the count has moved from 8 → 9 (php:8.3-fpm-trixie now has exactly 1 forge consumer)

Scenario: homelab PR can delete docker/nextcloud/app/Dockerfile
  Given FG-095 has shipped
  When I open the paired homelab PR
  Then docker/nextcloud/app/Dockerfile is deleted
   And docker-compose.yml.j2 reads `image: ghcr.io/bboortz/nextcloud-app-fpm-trixie:{{ nextcloud_app_image_tag | default('35') }}`
   And the Nextcloud service behaves identically to the pre-migration local build
```

## References

- Upstream release host: `download.nextcloud.com/server/releases/`
- Nextcloud source repo (reference only; not cloned at build time): `github.com/nextcloud/server`
- Homelab current recipe: `homelab/docker/nextcloud/app/` (to be deleted in paired PR)
- Pattern precedent for pre-builder shape: FG-061 (`pre-builder/node-slim-trixie`)
- Pattern precedent for atomic pair (new runtime anchor + first consumer): FG-079/FG-080 (`pre-builder/alpine-3` + `nginx-scratch-alpine`)
- Pattern precedent for tarball install with SHA256 pin: FG-072 (`pre-builder/zig-slim-trixie` Zig ziglang.org tarball)
- Pattern precedent for L4 app replacing a homelab local Dockerfile: FG-078 (`psitransfer-slim-trixie`)
- Pattern precedent for `ARG X_VERSION=""` build-time-resolved version: FG-084 (`psitransfer-slim-trixie` normalization)
- Plan: `docs/plan/FG-095-nextcloud-app-fpm-trixie-plan.md`
- Red test: `tests/acceptance/test_FG_095_nextcloud-app-fpm-trixie.sh`
