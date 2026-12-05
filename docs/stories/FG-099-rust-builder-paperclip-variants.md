---
id: FG-099
slug: rust-builder-paperclip-variants
status: draft           # draft → ready → in-progress → shipped
owner: bboortz
created: 2026-12-05
---

# FG-099 — Rust builder family + Paperclip core/full split

Follow-up to [FG-098](FG-098-paperclip-hermes-control-plane.md). FG-098 shipped
`paperclip-slim-trixie` with the optional agent-CLI extras bundled in (~6.4 GB)
and the native Rust Runner compiled from an **in-image rustup toolchain**
(RK-RUST workaround). That size forced the `publish-derivatives` timeout up to
40 min and makes every build/scan/push slow. FG-099 fixes both root causes:

1. **Rust becomes the fleet's 5th language family** (`arch.language-family-image-pair`,
   after Python/Go/Node/Zig): new `pre-builder/rust-slim-trixie` + `builder/rust-trixie`.
   The Paperclip Runner compiles on the shared, forge-signed Rust builder (with a
   warm cargo toolchain), retiring the per-image rustup install.
2. **Paperclip splits into two self-contained variants** (uptime-kuma ↔ future
   uptime-kuma-browser precedent):
   - **`paperclip-slim-trixie`** (redefined) — **core**: control plane + PWA +
     Runner, **without** the bundled agent CLIs (codex / claude-sdk / copilot /
     googleapis / opencode …). ~1.5 GB; fits the normal 16-min publish cap. The
     default, and all most operators need (Hermes is driven over the HTTP adapter).
   - **`paperclip-full-trixie`** (new) — core **+** the bundled agent-CLI extras,
     for operators who use Paperclip's local-CLI adapters. ~6.4 GB; carries the
     elevated publish timeout.

Both variants are built the same way — dual-builder: `builder/rust-trixie`
compiles the Runner, `builder/node-trixie` runs the pnpm/Turbo build, the runtime
is `base/node-slim-trixie`. Neither carries a rustup install.

The agent CLIs are kept as a **build-time variant choice, not a runtime sidecar**:
Paperclip resolves them from its own `node_modules` (spawned CLIs + imported
SDKs), so they must share the server's filesystem — a decoupled "CLI image"
reached over the network isn't viable. Two variants is the clean split.

## 9 canonical answers

See `_9-questions.md` for the question set.

1. **Who** — (a) the Forge maintainer adding a Rust toolchain family + a second
   Paperclip variant; (b) Benni as operator, who gets a lean default image and an
   opt-in heavy one.
2. **When** — fires when an operator pulls `paperclip-slim-trixie` (wants lean /
   HTTP-adapter-only) vs `paperclip-full-trixie` (wants local-CLI adapters), and
   nightly when the cron rebuilds the Rust family + both variants.
3. **What success looks like** —
   - `ghcr.io/bboortz/pre-builder/rust-slim-trixie` + `ghcr.io/bboortz/builder/rust-trixie`
     publish; `builder/rust-trixie` FROMs the pre-builder (Rule 7 green).
   - `paperclip-slim-trixie` ≤ ~2 GB, contains the Runner, contains **no** agent-CLI
     packages, serves the dashboard, and publishes within the restored 16-min cap.
   - `paperclip-full-trixie` contains the agent CLIs + Runner, serves the dashboard.
   - Neither Paperclip Dockerfile contains `rustup`; both `COPY --from` the Runner
     built on `builder/rust-trixie`.
   - `cosign verify` green on all four new/changed images.
4. **Urgency** — quality-of-life + supply-chain cleanliness (retires the RK-RUST
   hack + the 40-min cap relaxation). Not security-critical.
5. **Happy path** —
   1. Branch `feat/FG-099-rust-builder-paperclip-variants` + plan doc.
   2. Red acceptance tests (split per heavy image, FG-098 precedent):
      `test_FG_099a_rust-builder-family.sh`, `test_FG_099b_paperclip-slim-trixie.sh`
      (core, 16-min cell), `test_FG_099c_paperclip-full-trixie.sh` (heavy, 40-min cell).
   3. `images/pre-builder/rust-slim-trixie/` — `FROM rust:1-slim-trixie` +
      apt-upgrade + ca-certificates + dumb-init.
   4. `images/builder/rust-trixie/` — `FROM ${RUST_SLIM_REF}` + cargo/git/jq/make/
      syft (via `mirror/syft`). Rule 7 forge-rooted.
   5. `images/paperclip-slim-trixie/Dockerfile` — dual-builder; a
      `FROM ${BUILDER_RUST_REF} AS runner-builder` stage compiles the Runner crate;
      the node stage drops the agent-CLI prod deps (pnpm filter/prune) before
      `build:runtime`; runtime copies server bundle + Runner (no CLIs, no rustup).
   6. `images/paperclip-full-trixie/Dockerfile` — same, keeping the agent-CLI deps.
   7. Registrations: `_PRE_BUILDERS` += `pre-builder/rust-slim-trixie`;
      `_FORGE_BUILDERS` += `builder/rust-trixie`; `_UPSTREAM_ANCHORS` += `rust:1-slim-trixie`
      with `_EXPECTED` 9 → 10; `_KNOWN_REF_ARGS` += `RUST_SLIM_REF`, `BUILDER_RUST_REF`;
      dep-graph nodes; `_upstream_sources.py` consumer += `paperclip-full-trixie`.
   8. Revert `publish-derivatives` global cap 40 → 16; give only
      `paperclip-full-trixie` an elevated per-image cap (matrix-driven timeout,
      mirroring the FG-098b acceptance-cell pattern) + update FG-038.
   9. CAPs registered; `make check`; `make build && scan && verify` for all four.
6. **Edge cases / failure modes** —
   - **Chain depth** (FG-042 ≤ 5): `rust:1-slim-trixie` → `pre-builder/rust-slim-trixie`
     → `builder/rust-trixie` → (COPY-from into paperclip's builder stage). The Runner
     is COPY-from, not a FROM parent of the runtime, so the runtime chain
     (node family) is unchanged and stays ≤ 5.
   - **"core" pruning correctness** — dropping the agent-CLI prod deps must not break
     the server bundle (`build:runtime` may import some SDKs). If an SDK is import-only
     (bundled), it can't be pruned without disabling its adapter — the core build must
     disable those adapters, not just delete node_modules. A smoke asserts the CLIs are
     absent AND the server still boots + serves.
   - **Two 6.4 GB-class publishes** avoided — only `-full` is heavy; `-slim` is lean.
   - Rust upstream `rust:1-slim-trixie` floats the 1.x minor; pin a tested minor if a
     toolchain bump breaks the Runner compile.
7. **Out of scope** —
   - A runtime "agent-CLI sidecar" image (rejected — Paperclip needs the CLIs on its
     own filesystem; two variants is the split).
   - Migrating other images to `builder/rust-trixie` (none exist yet; it's reserved
     for future Rust-from-source consumers, e.g. `hc`).
   - Hermes (unchanged by this story).
8. **How do we know it's done?** — see Gherkin below.
9. **Capabilities delivered or extended** —

   - NEW `build.rust-slim-base` — `pre-builder/rust-slim-trixie` (forge-rooted Rust
     slim base; mirrors `build.zig-slim-base`).
   - NEW `build.shared-rust-builder` — `builder/rust-trixie` (shared from-Rust-source
     builder; mirrors `build.shared-zig-builder`).
   - NEW `image.paperclip-full` — Paperclip variant with the bundled agent-CLI extras.
   - EXT `arch.language-family-image-pair` — Rust is the 5th family (after Python/Go/
     Node/Zig); retires FG-098's in-image rustup exemption.
   - EXT `image.paperclip-slim` — redefined to **core** (no agent CLIs) + dual
     rust/node builder; reverts the FG-098 40-min publish-derivatives relaxation.
   - EXT `build.from-node-source` — first dual node+rust builder consumer.

## Gherkin acceptance

```
Scenario: Rust language-family pair lands forge-rooted
  Given rust:1-slim-trixie on Docker Hub
  When pre-builder/rust-slim-trixie and builder/rust-trixie are built
  Then builder/rust-trixie's last FROM resolves to pre-builder/rust-slim-trixie (Rule 7)
   And verify-no-upstream-drift _EXPECTED is 10 (rust anchor added)
   And `cargo --version` runs in builder/rust-trixie
```

```
Scenario: paperclip-slim-trixie is the lean core
  Given the agent-CLI prod deps are dropped at build time
  When paperclip-slim-trixie is built
  Then no @openai/codex, @anthropic-ai/claude-agent-sdk, @github/copilot, googleapis,
       or opencode package exists under /app
   And the native Runner binary IS present (built on builder/rust-trixie)
   And the Dockerfile contains no `rustup`
   And image size ≤ ~2 GB, within the restored 16-min publish-derivatives cap
   And it serves the dashboard on :3100 against postgres-slim-trixie:18
```

```
Scenario: paperclip-full-trixie carries the agent-CLI extras
  Given the full variant keeps the agent-CLI prod deps
  When paperclip-full-trixie is built
  Then the bundled agent-CLI packages ARE present under /app
   And the native Runner binary is present (built on builder/rust-trixie)
   And it serves the dashboard on :3100
   And it publishes within its elevated per-image cap
```

```
Scenario: both variants compile the Runner on the shared Rust builder
  Given builder/rust-trixie exists
  When either Paperclip variant is built
  Then its Dockerfile has a `FROM ${BUILDER_RUST_REF} AS runner-builder` stage
   And neither Dockerfile installs rustup
```

## References

- Supersedes/cleans up: [FG-098](FG-098-paperclip-hermes-control-plane.md) (in-image
  rustup RK-RUST; 40-min `publish-derivatives` relaxation)
- Backlog origin: `docs/plan/IDEAS.md` § `builder/rust-trixie`
- Plan: `docs/plan/FG-099-rust-builder-paperclip-variants-plan.md`
- Red tests: `tests/acceptance/test_FG_099a_rust-builder-family.sh`,
  `test_FG_099b_paperclip-slim-trixie.sh`, `test_FG_099c_paperclip-full-trixie.sh`
- Capabilities: `docs/specs/CAPABILITIES.md`
- Precedents: FG-065 (language-family pairs), FG-072 (Zig family), FG-048 (dual-builder), FG-098
