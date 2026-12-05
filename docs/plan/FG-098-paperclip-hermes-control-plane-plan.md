# FG-098 — Plan: Forge-signed images for the Paperclip + Hermes mobile control plane

**Story**: [`docs/stories/FG-098-paperclip-hermes-control-plane.md`](../stories/FG-098-paperclip-hermes-control-plane.md)
**Status**: draft → ready → shipped
**Branch**: `feat/FG-098-paperclip-hermes-control-plane`

## Design delta

Two new L4 images replace the two unsigned upstreams the homelab control-plane stack
(`~/git/homelab/HANDOFF-paperclip-hermes.md`) currently pulls. Postgres is **not** a new
image — Paperclip is repointed at the already-published `postgres-slim-trixie:18`.

- **`paperclip-slim-trixie`** — `build.from-node-source` (FG-050 pattern), cloned from
  `paperclipai/paperclip` (pnpm/Turbo monorepo) at the latest GitHub release, built on
  `builder/node-trixie`, final runtime `base/node-slim-trixie`. First pnpm-monorepo
  consumer and first to co-build a native Rust sidecar (the Paperclip Runner) from a
  pinned in-image rustup toolchain. `python3` added at runtime for the Python-CLI
  integration surface. Slim (shell + apt kept), nonroot uid 65532, `/hc` on `:3100`.
- **`hermes-app-trixie`** — `arch.parasitic-upstream-runtime` (FG-096 pattern), `FROM
  nousresearch/hermes-agent:v2026.8.13` + daily `apt-get upgrade` + forge labels. Upstream's
  s6-overlay + `entrypoint-dispatch.sh` + `uv`-locked Python runtime inherited verbatim.
  Third `_UPSTREAM_FROM_RUNTIME_EXEMPTIONS` member; drift-guard `_EXPECTED` unchanged (=9).

The compose/`.env` swap and the `hermes_local`-vs-HTTP-adapter wiring are runtime concerns
owned by a **paired homelab change**, not this story.

## Alternatives rejected

- **Hermes from source on `builder/python-trixie`** — would reproduce upstream's ~500-line
  s6/entrypoint + `uv.lock` + prebuilt dashboard for a 0-48h CVE-response edge over
  upstream's own daily rebuilds. The FG-095 liability; parasitic chosen (story iteration 1).
- **New `postgres:16` anchor** — handoff specified `postgres:16-alpine`, but PG 18 server is
  wire-compatible with Paperclip's client and already shipped. Reuse, don't rebuild.
- **`builder/rust-trixie` language-family pair now** — overkill for a single Rust consumer;
  FG-098 uses an in-image pinned rustup stage and backlogs the shared builder (`docs/plan/IDEAS.md`).
- **Scratch Paperclip** — a large Node runtime + static assets isn't worth the ldd-closure
  fight; slim matches uptime-kuma (story iteration 1).

## Breaking changes

None to Forge's public contract. The `cosign verify` command, identity regex (FG-094),
tag scheme (per-variant repo, FG-004), and attestation triple are unchanged. Two **new**
published references (`ghcr.io/bboortz/paperclip-slim-trixie:latest`,
`ghcr.io/bboortz/hermes-app-trixie:2026.8.13`) join the fleet; nothing existing changes.

## Open risks carried from the story

- **RK-RUST** — no `builder/rust-trixie`; the Runner builds from a pinned in-image rustup
  toolchain. Resolved for now; shared builder backlogged.
- **RK-PYRUNTIME** — `python3` added to the runtime apt block for Python-CLI integrations.
- **RK1 (first-build confirm points)** — RESOLVED during the first real build against
  the cloned repo + upstream's own Dockerfile: (a) the Rust Runner compiles transitively
  during `pnpm build` and is vendored into `server/dist`; (b) the prod entry is the
  **runtime bundle** `server/dist-runtime/index.mjs` (built via `pnpm --filter
  @paperclipai/server build:runtime`), NOT a plain `dist/index.js`; (c) the bundle bakes
  absolute `/app/...` paths for externalized native deps, so the builder must `WORKDIR
  /app` (not `/src`). A server-only `pnpm deploy` was tried and rejected — it ships the
  dev `./src/*.ts` exports and omits the UI. Final shape mirrors upstream: full app tree +
  prod-pruned `node_modules`, run the bundle.
- **RK3** — Hermes pinned to the v2026.8.13 release; bump = edit one FROM line.
- **Hermes API smoke sensitivity** — `smoke_api_models.sh` needs the container to reach
  PID 1 for s6; `HERMES_SMOKE_SKIP=1` escape hatch for constrained CI.

## Build validation + reference-deployment alignment

Both images were built and exercised locally (learnings folded back into the Dockerfiles):

- **hermes-app-trixie** (2.94 GB) — all 5 smokes pass; `gateway run` boots against a
  disposable volume and answers `GET /v1/models` with 200; entrypoint resolves to
  `/opt/hermes/docker/entrypoint-dispatch.sh`; apt-upgrade overlay consistent.
- **paperclip-slim-trixie** (6.43 GB with the agent-CLI extras opted in) — all 7 smokes
  pass; end-to-end it boots against `postgres-slim-trixie:18` on an internal network and
  serves the PWA dashboard (HTTP 200, page contains "PAPERCLIP").

Config + version learnings came from the homelab reference deployment
`~/git/homelab/docker/paperclip-hermes` (its README names these two forge images as its
Phase-2 migration targets):
- The server's default `local_trusted` auth mode refuses a non-loopback bind, so the image
  bakes `PAPERCLIP_DEPLOYMENT_MODE=authenticated` + `PAPERCLIP_DEPLOYMENT_EXPOSURE=private`
  + `SERVE_UI=true` + `HOME=/paperclip` (mirrors upstream's own Dockerfile defaults).
- Hermes pins **v2026.8.13** — the exact release the reference runs against its live
  `~/.hermes` (RK3). Confirmed present on Docker Hub.
- Postgres reuses `ghcr.io/bboortz/postgres-slim-trixie` exactly as the reference does.
- Still operator-supplied at runtime (not baked): `DATABASE_URL`, `BETTER_AUTH_SECRET`,
  `PAPERCLIP_AGENT_JWT_SECRET`, `PAPERCLIP_PUBLIC_URL`, and Hermes `API_SERVER_KEY`.

One gate not runnable in this environment: `make sign-local` / `make verify` (cosign local
keypair under `.cosign/` not provisioned here) — acceptance §8 covers it for CI.

## Merge plan

Blocking gates (`memory/workflow.md § Blocking gates`): hadolint, shellcheck, yamllint +
actionlint, `verify-sid-pins`, `verify-traceability`, `verify-dockerfile-conformance`,
`verify-no-upstream-drift` (=9), `verify-source-inventory`, dep-graph freshness, acceptance
test, and for both images `make build && make scan && make verify` + smoke suites + size +
scan-regression. No gate waived. Scan baselines are seeded empty and regenerated against the
first real build (`make scan-baseline-update IMAGE_DIR=<dir>`).

## Rollout plan

`dev` → `main` (CI fast-forward) → next 03:00 UTC cron publishes both digests. Paperclip
tracks upstream's latest GitHub release each cron; Hermes re-pulls the `v2026.8.13` tag digest.
Paired homelab PR flips `docker-compose.yml` image refs + adds `.env.example` afterward.

## Shipping evidence

Filled at pre-ship audit (step 6a). ✅ = concrete pointer exists; ⚠️/❌ blocks shipping.

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: Paperclip builds from Node source + serves | `tests/acceptance/test_FG_098b_paperclip-slim-trixie.sh` §5/§6 | ✅ built+served |
| Scenario: Paperclip carries Runner + Python-CLI | `images/paperclip-slim-trixie/tests/smoke_runner_present.sh` + `smoke_python_runtime.sh` | ✅ built+green |
| Scenario: Hermes parasitic-upstream shape | `tests/acceptance/test_FG_098a_hermes-app-trixie.sh` §1/§2/§3 | ✅ |
| Scenario: Hermes answers /v1/models on disposable state | `images/hermes-app-trixie/tests/smoke_api_models.sh` (via 098a §6) | ✅ built+green |
| Scenario: Both scanned + SBOM'd + cosign-verifiable | `build.yml` publish pipeline (keyless OIDC) + `ci-nightly` verify-published | ⚠️ (post-publish) |
| Scenario: Paperclip reaches forge Postgres | `tests/acceptance/test_FG_098b_paperclip-slim-trixie.sh` §6 (postgres-backed) | ✅ built+served |
| CAP `image.paperclip-slim` | `docs/specs/CAPABILITIES.md#imagepaperclip-slim` + `images/paperclip-slim-trixie/PROMISES.yaml` | ✅ |
| CAP `image.hermes-app-trixie` | `docs/specs/CAPABILITIES.md#imagehermes-app-trixie` + `images/hermes-app-trixie/PROMISES.yaml` | ✅ |
| CAP `arch.parasitic-upstream-runtime` (EXT) | `docs/specs/CAPABILITIES.md#archparasitic-upstream-runtime` (3rd member) | ✅ |
| CAP `build.from-node-source` (EXT) | `docs/specs/CAPABILITIES.md#buildfrom-node-source` (paperclip consumer) | ✅ |
| CAP `verify.consumer-cmd` (EXT) | two new `ghcr.io/bboortz/*` refs join the nightly verify-published matrix | ⚠️ (post-publish) |
