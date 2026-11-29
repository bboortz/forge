---
id: FG-096
slug: nextcloud-app-fpm-alpine
status: shipped
owner: bboortz
created: 2026-11-29
---

# FG-096 — Forge-signed Nextcloud FPM Alpine: parasitic-on-upstream variant with daily apk-upgrade overlay

FG-095 shipped `nextcloud-app-fpm-trixie:35` as a greenfield from-tarball Nextcloud build. The homelab-side agent audited it (`homelab/docs/handoff/forge-nextcloud-app-fpm-trixie.md`) and surfaced two P0 blockers — missing entrypoint shim + missing 29 of 34 PHP extensions — because reproducing upstream `nextcloud:fpm`'s full semantic contract via from-scratch rebuild is ~500 lines of maintenance liability for a 0-48h CVE-response edge over upstream's own daily rebuilds. FG-096 **pivots to the direct-FROM-upstream pattern**: a new sibling image `nextcloud-app-fpm-alpine` that FROMs `docker.io/library/nextcloud:35-fpm-alpine` and applies a thin forge-signed overlay (daily `apk upgrade` + ffmpeg + fcgi + homelab's two PHP configs). This matches the `postgres-slim-trixie: FROM postgres:18` precedent (`_UPSTREAM_FROM_RUNTIME_EXEMPTIONS`) and establishes a new architectural CAP `arch.parasitic-upstream-runtime` for the general pattern. FG-095's trixie image is **not retired** — it stays published as a sibling for any future greenfield consumer, and `pre-builder/php-fpm-trixie` stays as reserved infrastructure (like `pre-builder/debian-slim-sid` sits with zero consumers today).

Homelab's paired PR flips `docker/nextcloud/app/Dockerfile` (currently `FROM nextcloud:34-fpm-alpine`) to `image: ghcr.io/bboortz/nextcloud-app-fpm-alpine:35` in one deploy window — the on-disk + entrypoint + extension shape is byte-identical to upstream (which is what homelab already runs), only the FROM anchor and the cosign-verifiable identity change.

## 9 canonical answers

1. **Who** — Homelab operator running Nextcloud (gains cosign-verifiable Nextcloud FPM image + daily apk-upgrade cadence on top of upstream; drops the local build at deploy time); Forge maintainers (one more L4 runtime whose maintenance surface is "re-tag upstream + apk upgrade once a day" — ~zero engineering liability).
2. **When** — Fires every day at 03:00 UTC: daily cron re-resolves `nextcloud:35-fpm-alpine`, applies `apk upgrade --no-cache` on top of whatever upstream published, re-cosigns the digest. Also fires on each Nextcloud patch release upstream publishes (daily cron picks up the new sha automatically — no forge-side version bump needed within the pinned major).
3. **What success looks like** —
   - `images/nextcloud-app-fpm-alpine/` exists with Dockerfile, image.yaml, PROMISES.yaml, scan-baseline.json, sid-pins/.gitkeep, 8 smoke tests, php-optimization.ini + www.conf.
   - Dockerfile: literal `FROM nextcloud:35-fpm-alpine` + `RUN apk update && apk upgrade --no-cache && apk add --no-cache ffmpeg fcgi` + `COPY php-optimization.ini` + `COPY www.conf` + 5 OCI LABELs.
   - `_UPSTREAM_FROM_RUNTIME_EXEMPTIONS` in `scripts/verify-dockerfile-conformance.py` gains a second entry: `nextcloud-app-fpm-alpine: nextcloud:35-fpm-alpine`.
   - `_UPSTREAM_ALLOWLIST` gains `nextcloud:35-fpm-alpine`; `scripts/image_from_graph.py` gains the same + a `UP_NEXTCLOUD_FPM_ALPINE` node id so the dep graph renders.
   - **`verify-no-upstream-drift _EXPECTED` stays at 9** — `nextcloud:35-fpm-alpine` isn't a pre-builder anchor (it's a one-consumer runtime exemption, like `postgres:18`); drift guard doesn't count it.
   - CAPABILITIES.md: NEW `image.nextcloud-app-fpm-alpine` + NEW `arch.parasitic-upstream-runtime` (also retroactively applies to `postgres-slim-trixie`); soft "Also see" link added to FG-095's `image.nextcloud-app-fpm` section.
   - `ghcr.io/bboortz/nextcloud-app-fpm-alpine:35` + `:latest` published by `build.yml` (floating pair matching the stated tag strategy).
   - All 8 smoke tests pass; cosign verify against FG-094 regex identity passes on the new digest.
   - Homelab's `docker/nextcloud/docker-compose.yml.j2` flips `build: ./app` to `image: ghcr.io/bboortz/nextcloud-app-fpm-alpine:{{ nextcloud_app_image_tag | default('35') }}`; `docker/nextcloud/app/` is deleted in the paired homelab PR.
4. **Urgency** — **Moderate-to-high**. Homelab's current `nextcloud:34-fpm-alpine` has no daily patch cadence and no forge-signed cosign identity. Every day of delay is a day on the unsigned upstream base. Also: FG-096 unblocks homelab's HL-010 story draft→ready.
5. **Happy path** —
   1. Scaffold `images/nextcloud-app-fpm-alpine/` with Dockerfile (6 directives: FROM + 2x ARG + 5x LABEL + 1x RUN apk + 2x COPY + 1x WORKDIR). Mirrors `docker/nextcloud/app/Dockerfile` from homelab byte-for-byte except FROM target + added forge OCI labels.
   2. Copy homelab's `php-optimization.ini` + `www.conf` into the image dir (same content FG-095 already carries — copy from there).
   3. 8 smoke tests: smoke_entrypoint_present + smoke_nextcloud_src_present + smoke_php_configs + smoke_media_tools + smoke_apk_upgraded + smoke_nextcloud_version + smoke_size + smoke_has_shell.
   4. image.yaml: `tag: "35"` + `repo: nextcloud-app-fpm-alpine` + `platforms: [linux/amd64]` + no `depends_on` (upstream-sourced; mirrors `postgres-slim-trixie` shape).
   5. PROMISES.yaml: 8 promises, one per smoke; `image: nextcloud-app-fpm-alpine`; `version: "0.1"`.
   6. Scripts: `verify-dockerfile-conformance.py` gains two edits (allowlist + exemptions); `image_from_graph.py` gains two edits (anchors + node ids). No `_EXPECTED` bump.
   7. CAPABILITIES.md: two NEW CAPs + one soft cross-reference edit on `image.nextcloud-app-fpm`. INDEX.md: FG-096 row. memory/design-decisions.md: extend FG-051 Alpine exception subsection with one short paragraph.
   8. Red test `tests/acceptance/test_FG_096_nextcloud-app-fpm-alpine.sh`: 7 sections covering layout + Dockerfile shape + invariant-script edits + build + smokes + dep graph + CAP registration. Fails before implementation.
   9. `make test-fast` green; local build + scan via `make scan-baseline-update IMAGE_DIR=nextcloud-app-fpm-alpine`; all 8 smokes green.
   10. PR → dev → merge → chore(FG-096: shipped) → ci-release → `build.yml workflow_dispatch -f images=nextcloud-app-fpm-alpine`. Verify cosign on the published digest.
   11. Reply on homelab's handoff doc with the FG-096 SHA; homelab flips compose + deletes `docker/nextcloud/app/`.
6. **Edge cases / failure modes** —
   - **Upstream `nextcloud:35-fpm-alpine` moves silently**: the moving tag is the design — daily cron re-resolves every 24h. If upstream ships a broken patch release, forge CI's smoke sweep catches it before cosign-signing.
   - **Upstream retires `35-fpm-alpine`**: eventually they'll stop building it (Nextcloud 36+ deprecation path). Forge's daily cron will fail the pull step loudly; operator has time to migrate to a future `nextcloud-app-fpm-alpine:36`.
   - **apk upgrade introduces a breaking change inside Alpine's package set**: unlikely for the ffmpeg + fcgi subset; daily cron's smoke sweep catches binary regressions.
   - **homelab PHP configs drift** (someone edits `php-optimization.ini` in homelab's repo without updating the forge copy): the two copies live independently; forge is now the source of truth for the deployed configs. Document in the plan doc that homelab's `docker/nextcloud/app/php-optimization.ini` + `www.conf` get deleted by the paired PR.
   - **Alpine's apk advisory DB has a CRITICAL CVE that upstream hasn't patched yet**: grype flags it; we accept it via `scan.nonzero-accepted` (same shape as all slim variants); `apk upgrade` catches it the day Alpine ships the fix. If a CVE lingers > 30 days, operator decision to pin or sid-equivalent.
   - **Upstream entrypoint semantic change in a future `nextcloud:36-fpm-alpine`**: when we bump the major, re-read upstream's `/entrypoint.sh` + update the FG-NNN-major-bump story's acceptance. Not a problem for FG-096.
7. **Out of scope** —
   - A `nextcloud-app-fpm-trixie` retirement — FG-095 stays published as a sibling (user's explicit decision). `pre-builder/php-fpm-trixie` also stays (reserved infra, zero consumers today).
   - A Nextcloud major-version bump (NC 36). Separate FG when `36.0.3+` ships.
   - Supervisord / cron / preview-pre-gen / S3 object store inside the container — homelab's concerns + ownership, same as FG-095.
   - Deleting homelab's `docker/nextcloud/app/` — paired homelab PR.
   - BLAKE/PGP-signature verification of the upstream Nextcloud digest — Docker Hub + forge's cosign-on-top is the trust chain; adding upstream signature verification is a future FG if it becomes a real concern.
   - Multi-arch (arm64). amd64-only for V1; matches current forge policy.
   - Promotion of `arch.parasitic-upstream-runtime` into a wider policy document beyond CAPABILITIES.md's entry. The CAP itself is the policy surface.
8. **How we know it's done** — see Gherkin + `tests/acceptance/test_FG_096_nextcloud-app-fpm-alpine.sh`. After publish: `docker pull ghcr.io/bboortz/nextcloud-app-fpm-alpine:35` resolves; `docker run --rm --entrypoint=/bin/sh …:35 -c 'ls /usr/src/nextcloud/version.php /entrypoint.sh'` prints both; cosign verify green; homelab's cutover deploy (replace `build: ./app` with the forge image) runs with zero behavioural change vs their current `nextcloud:34-fpm-alpine` + apk add + custom configs setup.
9. **Capabilities delivered or extended** —
   - NEW `image.nextcloud-app-fpm-alpine` — forge-signed Nextcloud FPM Alpine runtime; direct-FROM-upstream + apk-upgrade overlay + ffmpeg + fcgi + homelab's PHP tunings baked in; serves FastCGI on :9000; cosign-verifiable identity; daily-cron patched.
   - NEW `arch.parasitic-upstream-runtime` — architectural pattern for L4 runtimes that FROM a Docker Hub upstream image directly + apply only an apt/apk-upgrade overlay + optional minimal package additions. Used when upstream ships the canonical install path AND rebuilding from source would reproduce upstream's own entrypoint/config logic. Allowlisted via `_UPSTREAM_FROM_RUNTIME_EXEMPTIONS` in `verify-dockerfile-conformance.py`. Members (post-FG-096): `postgres-slim-trixie` (postgres:18 — first case), `nextcloud-app-fpm-alpine` (nextcloud:35-fpm-alpine — second case). Future candidates named explicitly in CAPABILITIES.md: `forgejo`, `gitea`, `mattermost-team-edition`.
   - EXT `image.nextcloud-app-fpm` (from FG-095) — gains a soft "Also see" cross-reference to the new Alpine sibling. FG-095's trixie image remains published; no deprecation.
   - EXT `verify.consumer-cmd` — one more image verifiable via the FG-094 regex identity.

## Gherkin acceptance

```
Scenario: images/nextcloud-app-fpm-alpine/ has the standard forge shape
  Given FG-096 has shipped
  When I ls images/nextcloud-app-fpm-alpine/
  Then I see Dockerfile, image.yaml, PROMISES.yaml, scan-baseline.json, sid-pins/, tests/
   And images/nextcloud-app-fpm-alpine/Dockerfile FROMs nextcloud:35-fpm-alpine literally
   And apk update + apk upgrade --no-cache + apk add --no-cache ffmpeg fcgi is a single RUN
   And image.yaml declares tag: "35" + repo: nextcloud-app-fpm-alpine

Scenario: _UPSTREAM_FROM_RUNTIME_EXEMPTIONS gains the second entry
  Given FG-096 has shipped
  When I grep scripts/verify-dockerfile-conformance.py
  Then _UPSTREAM_FROM_RUNTIME_EXEMPTIONS contains `nextcloud-app-fpm-alpine: nextcloud:35-fpm-alpine`
   And _UPSTREAM_ALLOWLIST contains `nextcloud:35-fpm-alpine`
   And verify-dockerfile-conformance.py exits 0

Scenario: verify-no-upstream-drift stays at _EXPECTED=9
  Given FG-096 has shipped
  When I run bash scripts/verify-no-upstream-drift.sh
  Then it passes
   And _EXPECTED is unchanged (9) — the new upstream is a runtime exemption, not a pre-builder anchor

Scenario: image builds + all 8 smokes pass
  Given FG-096 has shipped
  When I run `bash scripts/build-image.sh nextcloud-app-fpm-alpine`
  Then forge-local/nextcloud-app-fpm-alpine:35 materializes
   And every smoke test under images/nextcloud-app-fpm-alpine/tests/ exits 0

Scenario: upstream entrypoint + /usr/src/nextcloud/version.php present
  Given FG-096 has shipped + built
  When I inspect the image contents
  Then /entrypoint.sh is executable
   And /usr/src/nextcloud/version.php declares $OC_VersionString = '35.'

Scenario: homelab's two PHP configs are overlaid
  Given FG-096 has shipped + built
  When I inspect the image contents
  Then /usr/local/etc/php/conf.d/php-optimization.ini contains apc.shm_size=1G
   And /usr/local/etc/php-fpm.d/www.conf contains `listen = 9000` + `ping.path = /ping` + `ping.response = pong`

Scenario: ffmpeg + cgi-fcgi are present on top of upstream
  Given FG-096 has shipped + built
  When I inspect the image contents
  Then /usr/bin/ffmpeg is executable
   And /usr/bin/cgi-fcgi is executable
   (Alpine busybox path; upstream nextcloud:fpm-alpine doesn't include these)

Scenario: dep graph includes the new L4 + upstream edge
  Given FG-096 has shipped
  When I run python3 scripts/image_from_graph.py --emit=mermaid
  Then the output contains `UP_NEXTCLOUD_FPM_ALPINE` with label `nextcloud:35-fpm-alpine<br/>docker.io`
   And an edge `UP_NEXTCLOUD_FPM_ALPINE ==> nextcloud-app-fpm-alpine`

Scenario: CAPs registered + traceability green
  Given FG-096 has shipped
  When I run bash scripts/verify-traceability.sh
  Then it passes
   And docs/specs/CAPABILITIES.md contains sections for ### image.nextcloud-app-fpm-alpine + ### arch.parasitic-upstream-runtime
   And docs/specs/CAPABILITIES.md's ### image.nextcloud-app-fpm section carries an "Also see: image.nextcloud-app-fpm-alpine" line

Scenario: homelab PR can cut over nextcloud:34-fpm-alpine → nextcloud-app-fpm-alpine:35
  Given FG-096 has shipped + published to GHCR
  When homelab's HL-010 feat branch flips docker-compose.yml.j2's `build: ./app` to `image: ghcr.io/bboortz/nextcloud-app-fpm-alpine:35`
  Then `docker/nextcloud/app/` can be deleted (zero compose refs remain)
   And the service behaves identically to the pre-migration local build (same upstream base, same overlay, same configs)

Scenario: cosign verify against the FG-094 regex identity
  Given FG-096 has shipped + published
  When I run `cosign verify --certificate-identity-regexp '^https://github\.com/bboortz/forge/\.github/workflows/build\.yml@refs/heads/.*$' --certificate-oidc-issuer https://token.actions.githubusercontent.com ghcr.io/bboortz/nextcloud-app-fpm-alpine:35`
  Then exit code is 0
```

## References

- Homelab handoff (motivated the pivot): `homelab/docs/handoff/forge-nextcloud-app-fpm-trixie.md`
- Homelab consumer story: `homelab/docs/stories/HL-010-nextcloud-forge-image.md`
- FG-095 (sibling image; stays as sibling, no retirement): `docs/stories/FG-095-nextcloud-app-fpm-trixie.md`
- Upstream image (what we FROM): `docker.io/library/nextcloud:35-fpm-alpine`
- Precedent for direct-FROM-upstream pattern: `images/postgres-slim-trixie/Dockerfile` (FG-026; `FROM postgres:18`; first `_UPSTREAM_FROM_RUNTIME_EXEMPTIONS` entry)
- FG-051 Alpine exception subsection (where the memory doc update lands): `memory/design-decisions.md § "Base distribution — Debian trixie (not Wolfi, not Alpine)"`
- Prior forge-image adoption pattern: PR #185 (nginx-scratch-trixie), PR #207 (FG-095 nextcloud-app-fpm-trixie initial ship)
- Plan: `docs/plan/FG-096-nextcloud-app-fpm-alpine-plan.md`
- Red test: `tests/acceptance/test_FG_096_nextcloud-app-fpm-alpine.sh`
