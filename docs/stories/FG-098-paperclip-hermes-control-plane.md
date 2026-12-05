---
id: FG-098
slug: paperclip-hermes-control-plane
status: draft           # draft → ready → in-progress → shipped
owner: bboortz
created: 2026-12-05
---

# FG-098 — Forge-signed images for the Paperclip + Hermes mobile control plane

Benni runs a self-hosted mobile control plane (handoff `HANDOFF-paperclip-hermes.md`
in `~/git/homelab`): **Paperclip** (a control-plane + PWA dashboard over multiple
agents) driving **Hermes** (Nous Research's self-hosted agent engine) over an
internal Docker network, with Postgres for Paperclip state. Today the compose pulls
three unsigned upstream images — `ghcr.io/ben-ranford/paperclip` (a community
nightly), `nousresearch/hermes-agent`, and `postgres:16-alpine`. This story replaces
the two net-new ones with Forge-signed, grype-scanned, daily-patched equivalents so
the whole stack is cosign-verifiable; Postgres reuses the already-published
`postgres-slim-trixie:18`.

Two new images ship as one atomic pair:

- **`paperclip-slim-trixie`** (L4) — Node/TypeScript control plane built **from
  source** on `builder/node-trixie` → `base/node-slim-trixie`, exactly the
  `uptime-kuma-slim-trixie` shape (`build.from-node-source`) but pnpm/Turbo instead
  of npm. Includes the optional native **Rust Runner** + Python-CLI integration
  surface (operator choice — see Risk RK-RUST).
- **`hermes-app-trixie`** (L4) — **parasitic-upstream-runtime** (`FROM
  nousresearch/hermes-agent:<major>` + daily `apt-get upgrade` + forge labels/
  signing), the FG-096 Nextcloud-Alpine pattern. Hermes ships a Debian-trixie image
  with s6-overlay supervision and a heavy `entrypoint-dispatch.sh`; rebuilding that
  from source (uv.lock + s6-rc + profile reconciliation + prebuilt dashboard) is the
  FG-095 liability we deliberately decline.

Postgres: **no new image** — Paperclip is repointed at `postgres-slim-trixie:18`
(PG 18 server is wire-compatible with Paperclip's client; the handoff's `16-alpine`
on-disk format isn't required for a fresh deployment).

The compose/`.env` swap and the `hermes_local`-vs-HTTP-adapter wiring are **runtime
concerns owned by a paired homelab change**, not this story — Forge only produces the
images (see Out of scope).

## 9 canonical answers

See `_9-questions.md` for the question set.

1. **Who** — Benni as a homelab operator (consumer of Forge images) wanting a
   cosign-verifiable, continuously-patched supply chain under his phone-facing agent
   control plane; secondarily the Forge maintainer adding two fleet images.
2. **When** — fires when the operator deploys/upgrades the Paperclip+Hermes stack and
   wants `cosign verify` to pass on every image reference, and nightly when the
   03:00 UTC cron re-resolves upstream + re-applies apt-upgrade on both new images.
3. **What success looks like** —
   - `docker pull ghcr.io/bboortz/paperclip-slim-trixie:latest` and
     `ghcr.io/bboortz/hermes-app-trixie:<major>` both resolve and `cosign verify`
     green against the FG-094 identity regex.
   - `paperclip-slim-trixie` boots its control-plane server and serves the dashboard
     (HTTP 200 on its health path); the Rust Runner binary + Python CLI integration
     surface are present in the image.
   - `hermes-app-trixie` carries upstream's s6/entrypoint verbatim, shows
     apt-upgrade state newer than the base, boots `gateway run`, and answers
     `GET /v1/models` with 200 against a throwaway `~/.hermes` copy.
   - grype scan + syft SBOM attached to both digests; sizes within the smoke ceiling.
4. **Urgency** — quality-of-life / supply-chain hardening. Not security-critical
   (no known CVE driving it); it closes an unsigned-upstream gap for a stack the
   operator runs daily.
5. **Happy path** —
   1. Story → `ready`; branch `feat/FG-098-paperclip-hermes-control-plane` + plan doc.
   2. Red acceptance tests `tests/acceptance/test_FG_098a_hermes-app-trixie.sh` + `test_FG_098b_paperclip-slim-trixie.sh` (split so the heavy Paperclip build gets its own matrix cell).
   3. `images/paperclip-slim-trixie/` — 2-stage (builder/node-trixie → base/node-slim-trixie),
      pnpm install + Turbo build, build the Rust Runner, assemble `/out`, syft SBOM,
      slim runtime + `/hc` HEALTHCHECK + dumb-init. `image.yaml tag: "latest"`,
      GitHub-release-latest resolution (FG-050 pattern), `depends_on: [base/node-slim-trixie]`.
   4. `images/hermes-app-trixie/` — `FROM nousresearch/hermes-agent:v2026.8.13`
      + `apt-get update && apt-get -y upgrade` + forge LABELs; inherit upstream
      ENTRYPOINT/CMD. Register in `_UPSTREAM_FROM_RUNTIME_EXEMPTIONS`.
   5. Smoke suites under each `images/<name>/tests/`; CAPs registered; `make check`.
   6. `make build && make scan && make verify` locally for both; PR to `dev`.
   7. Daily cron publishes after `dev → main` promotion. Paired homelab PR flips the
      compose image refs.
6. **Edge cases / failure modes** —
   - **RK-RUST**: `builder/node-trixie` has **no Rust toolchain** and Forge has no
     `builder/rust-trixie`. Building Paperclip's native Runner needs one. Resolution
     this story: install a pinned `rustup`/`rust` toolchain in a dedicated Rust
     builder stage of `paperclip-slim-trixie`'s Dockerfile (self-contained, committed
     version + checksum). Flagged for a future clean path: promote to a shared
     `builder/rust-trixie` language-family pair if a second Rust consumer appears.
   - **RK-PYRUNTIME**: Python-CLI integrations need `python3` **at runtime**;
     `base/node-slim-trixie` is Node-only. Either add `python3` in the runtime apt
     block (slim keeps apt) or scope the Python-CLI surface to build-time only.
     Decide in the plan.
   - **RK3 (state-schema drift)**: resolved by pinning the **exact** upstream CalVer
     release `v2026.8.13` — the version the homelab reference deployment
     (`~/git/homelab/docker/paperclip-hermes`) already runs against the live
     `~/.hermes`. Bumping = edit the one literal FROM line after testing the new
     release against a `~/.hermes` copy. (Supersedes the earlier floating-major idea:
     Hermes uses CalVer `vYYYY.M.D`, so there is no stable "minor line" to float.)
   - pnpm/Turbo monorepo may build multiple workspace packages — assemble only the
     control-plane server + web dist + runner into `/out`, drop dev deps
     (`pnpm prune --prod`) as uptime-kuma drops its devDeps.
   - Hermes parasitic image can't be fully exercised without real config; the API
     smoke runs against a throwaway copy, never the operator's live `~/.hermes`.
   - Upstream `nousresearch/hermes-agent` tag/schema could change shape between
     rebuilds; parasitic means we inherit that — the smoke is the regression oracle.
7. **Out of scope** —
   - The homelab `docker-compose.yml` / `.env` swap, the `hermes_local`-vs-HTTP
     adapter decision, Paperclip↔Hermes HTTP-adapter schema (handoff RK1), and the
     Android PWA install (handoff T7). All runtime/integration concerns for a paired
     homelab change.
   - A new `postgres:16` anchor (reusing `postgres-slim-trixie:18`).
   - A general `builder/rust-trixie` language-family pair (RK-RUST uses an in-image
     Rust stage; the shared builder is a later story if a second Rust consumer lands).
   - A scratch Paperclip variant (slim chosen; scratch is a future sibling if asked).
8. **How do we know it's done?** — see Gherkin below.
9. **Capabilities delivered or extended** —

   - NEW `image.paperclip-slim` — Forge builds the Paperclip control plane + PWA
     dashboard from Node/pnpm source (plus native Rust Runner) on
     `base/node-slim-trixie`; serves the dashboard with a `/hc` HEALTHCHECK.
   - NEW `image.hermes-app-trixie` — forge-signed, daily-apt-upgraded Hermes agent
     runtime via the parasitic-upstream pattern; inherits upstream s6/entrypoint.
   - EXT `arch.parasitic-upstream-runtime` — adds `nousresearch/hermes-agent` as the
     **third** `_UPSTREAM_FROM_RUNTIME_EXEMPTIONS` member (after `postgres:18`,
     `nextcloud:35-fpm-alpine`); `_EXPECTED` drift counter unchanged (not an anchor).
   - EXT `build.from-node-source` — first pnpm/Turbo-monorepo consumer (uptime-kuma
     used npm) and first to co-build a native Rust sidecar in the same image.
   - EXT `verify.consumer-cmd` — two new `ghcr.io/bboortz/*` references join the
     documented cosign-verify set + the nightly `verify-published` matrix.

## Gherkin acceptance

```
Scenario: Paperclip builds from Node source and serves its dashboard
  Given builder/node-trixie (corepack/pnpm) and base/node-slim-trixie
  When paperclip-slim-trixie is built from the pinned Paperclip release
  Then the control-plane server starts under dumb-init as a nonroot user
   And an HTTP GET on its health path returns 200
   And the image size is within the smoke ceiling (upstream community image × headroom)
```

```
Scenario: Paperclip image carries the optional Runner + Python-CLI surface
  Given the operator chose to include the optional extras
  When paperclip-slim-trixie is inspected
  Then the native Rust Runner binary is present and executable
   And the Python-CLI integration surface is available per RK-PYRUNTIME resolution
```

```
Scenario: Hermes ships as a forge-signed parasitic-upstream runtime
  Given hermes-app-trixie FROMs nousresearch/hermes-agent:v2026.8.13
  When the image is built
  Then verify-dockerfile-conformance passes with hermes-app-trixie in _UPSTREAM_FROM_RUNTIME_EXEMPTIONS
   And the s6-overlay init + entrypoint-dispatch entrypoint are present verbatim
   And installed-package state is newer than the upstream base (apt-upgrade applied)
   And verify-no-upstream-drift _EXPECTED is unchanged
```

```
Scenario: Hermes answers the OpenAI-compatible API against throwaway state
  Given a disposable copy of a minimal ~/.hermes mounted at the data path
  When the container runs `gateway run` with the API server enabled
  Then GET /v1/models returns HTTP 200
   And no bytes are written to the operator's real ~/.hermes
```

```
Scenario: Both images are scanned, SBOM'd and cosign-verifiable
  Given paperclip-slim-trixie and hermes-app-trixie are built locally
  When make scan and make verify run against each local digest
  Then a grype scan result and a syft CycloneDX SBOM are attached
   And cosign verify succeeds against the FG-094 certificate-identity regex
```

```
Scenario: Paperclip reaches the reused forge Postgres
  Given postgres-slim-trixie:18 on the internal network
  When paperclip-slim-trixie is configured with DATABASE_URL to that service
  Then Paperclip connects and initializes its schema without error
```

## References

- Handoff: `~/git/homelab/HANDOFF-paperclip-hermes.md`
- Plan: `docs/plan/FG-098-paperclip-hermes-control-plane-plan.md` (to be created at step 2)
- Red tests: `tests/acceptance/test_FG_098a_hermes-app-trixie.sh` + `tests/acceptance/test_FG_098b_paperclip-slim-trixie.sh` (step 3)
- Template precedents: `images/uptime-kuma-slim-trixie/` (Node-from-source) and
  `images/nextcloud-app-fpm-alpine/` (parasitic-upstream, FG-096)
- Capabilities: `docs/specs/CAPABILITIES.md` — `build.from-node-source`,
  `arch.parasitic-upstream-runtime`, `verify.consumer-cmd`
