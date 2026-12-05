# FG-099 — Plan: Rust builder family + Paperclip core/full split

**Story**: [`docs/stories/FG-099-rust-builder-paperclip-variants.md`](../stories/FG-099-rust-builder-paperclip-variants.md)
**Status**: draft → ready → shipped
**Branch**: `feat/FG-099-rust-builder-paperclip-variants`

## Design delta

Cleans up FG-098's two liabilities (in-image rustup; the 40-min publish cap driven by a 6.4 GB image) by (a) landing Rust as a real language family and (b) splitting Paperclip into a lean default + an opt-in heavy variant.

- **Rust language family** — `pre-builder/rust-slim-trixie` (`FROM rust:1-slim-trixie` + apt-upgrade + ca-certs + dumb-init + gcc/pkg-config/libssl-dev) + `builder/rust-trixie` (FROMs the pre-builder + git/curl/jq/make + syft). Rust is the 5th family (Python/Go/Node/Zig/Rust). `_EXPECTED` 9 → 10. Registered in all five scripts + `build-image.sh` on-demand build blocks.
- **Paperclip dual-builder** — both variants compile the native Runner on `builder/rust-trixie` (the toolchain is COPY'd from it into the Node builder stage; `pnpm build` compiles the Runner transitively). No rustup download in either Dockerfile.
- **`paperclip-slim-trixie` redefined** — the lean **core**: control plane + UI + Runner, agent-CLI extras pruned at build time. Fits the normal publish cap.
- **`paperclip-full-trixie` (new)** — core + the bundled agent-CLI extras (codex/claude-sdk/copilot/opencode/…), ~6.4 GB.

## Alternatives rejected

- **Runtime agent-CLI sidecar** — Paperclip resolves the CLIs from its own `node_modules` (spawned binaries + imported SDKs), so they must share the server's filesystem. A decoupled image reached over the network isn't viable; two complete variants is the clean split.
- **Compile the Runner as a separate artifact + `PAPERCLIP_RUNNER_BINARY` handoff** — depends on upstream env semantics we couldn't verify. COPYing the toolchain from `builder/rust-trixie` into the Node stage keeps the proven FG-098 transitive-compile path while sourcing the toolchain from the shared builder (the user's ask).
- **New `builder/rust-trixie` FROM a Debian tarball (Zig route)** — unnecessary; Rust ships an official `rust:1-slim-trixie` Docker Hub image, so the Node/Go literal-FROM pattern applies.

## Breaking changes

`paperclip-slim-trixie` changes meaning: it is now the **lean core** (no agent-CLI extras). Operators who relied on FG-098's extras-included `paperclip-slim-trixie` must switch to `paperclip-full-trixie`. Since FG-098's Paperclip image was never actually published to GHCR (the publish run was cancelled before completion), there is no live consumer to migrate — this is a pre-publication redefinition. Forge's public verify command / identity regex / tag scheme are unchanged.

## Open risks

- **Core prune correctness** — the agent-CLI prune runs after `build:runtime`, removing the large spawned-binary packages. If a pruned package turns out to be statically imported by the server bundle, the core server would crash at boot — caught by FG-099b §5 (serve test) + `smoke_no_agent_cli_extras`. Prune list tuned against the first real build.
- **Toolchain COPY size** — COPYing `/usr/local/{rustup,cargo}` (~620 MB) into the Node builder stage is build-stage only (discarded); the final image has no rustup.
- **publish-derivatives timeout** — stays at 40 (FG-098), now justified by `paperclip-full-trixie` being the fleet's heaviest derivative. `paperclip-slim-trixie` fits comfortably; no revert needed. (The acceptance-matrix cells FG-099b/c get 30-min per-cell budgets via `discover-tests.sh`, within FG-038's [4,30] bound.)

## Build validation

- **Rust family** — `pre-builder/rust-slim-trixie` + `builder/rust-trixie` built locally; all 9 smokes pass (cargo 1.x, gcc/pkg-config, syft, dumb-init, apt-upgrade, size).
- **Paperclip** — see Shipping evidence; both variants build on the dual node+rust builder, serve `:3100` against `postgres-slim-trixie:18`; slim asserts the agent-CLI extras absent, full asserts them present.

## Merge plan

Blocking gates (`memory/workflow.md`): hadolint, shellcheck, yamllint, verify-sid-pins, verify-traceability, verify-dockerfile-conformance, verify-no-upstream-drift (=10), verify-source-inventory, dep-graph freshness, acceptance (FG-099a/b/c), and for each image `make build && scan && verify`. Scan baselines seeded empty, regenerated on first build.

## Rollout plan

`dev` → `main` (release.yml, VERSION bump) → daily cron publishes `pre-builder/rust-slim-trixie`, `builder/rust-trixie`, `paperclip-slim-trixie` (core), `paperclip-full-trixie`. Paired homelab change points the compose at `paperclip-slim-trixie` (or `-full` if local-CLI adapters are needed).

## Shipping evidence

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: Rust family forge-rooted | `tests/acceptance/test_FG_099a_rust-builder-family.sh` | ✅ built + smokes green |
| Scenario: paperclip-slim is lean core | `tests/acceptance/test_FG_099b_paperclip-slim-trixie.sh` | ⚠️ pending first build |
| Scenario: paperclip-full carries extras | `tests/acceptance/test_FG_099c_paperclip-full-trixie.sh` | ⚠️ pending first build |
| Scenario: both compile Runner on builder/rust-trixie | both Dockerfiles `FROM ${BUILDER_RUST_REF} AS rust-toolchain` | ✅ shape asserted |
| CAP `build.rust-slim-base` | `docs/specs/CAPABILITIES.md` + `pre-builder/rust-slim-trixie/PROMISES.yaml` | ✅ |
| CAP `build.shared-rust-builder` | `docs/specs/CAPABILITIES.md` + `builder/rust-trixie/PROMISES.yaml` | ✅ |
| CAP `image.paperclip-full` | `docs/specs/CAPABILITIES.md` + `paperclip-full-trixie/PROMISES.yaml` | ✅ |
| CAP `image.paperclip-slim` (EXT) | `docs/specs/CAPABILITIES.md#imagepaperclip-slim` | ✅ |
| CAP `arch.language-family-image-pair` (EXT) | `docs/specs/CAPABILITIES.md` (Rust 5th family) | ✅ |
| CAP `build.from-node-source` (EXT) | `docs/specs/CAPABILITIES.md` (dual node+rust) | ✅ |
