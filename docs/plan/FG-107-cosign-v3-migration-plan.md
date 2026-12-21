# FG-107 — Plan: Migrate signing and verifying from cosign v2 to v3, staged so no consumer breaks

**Story**: [`docs/stories/FG-107-cosign-v3-migration.md`](../stories/FG-107-cosign-v3-migration.md)
**Status**: draft
**Branch**: `feat/FG-107-cosign-v3-migration` (phase 1), `feat/FG-107b-cosign-dual-format` (phase 2), `feat/FG-107c-cosign-bundle-only` (phase 3)

Three phases, each its own PR, release and canary. The story ships when phase 3 is released. Every phase is reversible by reverting its PR, because old digests keep the signatures they were published with.

| Phase | What changes for consumers | Earliest start | Exit criterion |
|---|---|---|---|
| 1 — binary swap | nothing (registry keeps `.sig`/`.att`) | now | canary digest verifies with v2.4.3, v2.6.6, v3 |
| 2 — dual format | nothing breaks; bundle format appears alongside | after phase 1 is released | canary proves GHCR storage, v2.6.6 keyless-bundle verify, unauthenticated attestation download |
| 3 — bundle only | verifiers below v2.6.5 fail closed | ≥ 90 days after phase 2's first publish (target: the 2027-05-17 review, so phase 2 by 2027-02-15) | README floor published; homelab + Beaconry confirmed on ≥ v2.6.5 |

## Design delta

**One signing helper instead of 29 call sites.** `build.yml` has 29 `cosign sign` / `cosign attest` lines across its 5 publish jobs (`publish-mirrors`, `publish-pre-builders`, `publish-builders`, `publish-base`, `publish-derivatives`). Phase 1 moves them into `scripts/cosign-sign-attest.sh <ref@digest> <sbom.json> <grype.json>`. The script holds the phase as a single variable, `FORGE_SIGN_FORMATS` (`legacy` → `legacy bundle` → `bundle`). Phases 2 and 3 then change one line in one file, and the acceptance test reads the same variable. The script refuses a tag reference (it requires `@sha256:`), which bakes in the "never sign a tag" rule from `memory/supply-chain.md`.

**Phase 1 — pin the v3 binary, keep the legacy format.**
- Bump `gcr.io/projectsigstore/cosign:v2.6.6` to the latest v3.1.x (v3.1.7 on 2026-12-21) in `build.yml`, `ci-branch.yml` and `ci-nightly.yml`. The image keeps `/ko-app/cosign` (checked with v3.1.6), so `scripts/install-tool-from-docker.sh` is unchanged.
- In `Makefile` `tools`, change the download URL to the same v3 version.
- In `scripts/check-upstream-versions.py`, move the cosign `Pin` to the v3 track: OSV module `github.com/sigstore/cosign/v3`, drop the `GHSA-wfqv-66vq-46rm` accepted entry (fixed in 3.0.5), and drop the "v2 line by policy" note.
- The helper signs with `--new-bundle-format=false --use-signing-config=false` (spike: v3 then writes `.sig`/`.att` exactly as v2 did, and v2.4.3 verifies it). Both flags are deprecated in v3, so phases 1–2 must not bump past a v3 release that removes them. `docs/specs/version-audit.md` gains that check for cosign bumps.

**Local signing on v3.** `make sign-local` currently fails on v3 (`--tlog-upload=false is not supported with --signing-config`).
- Commit `scripts/cosign/signing-config-local.json`. It is the output of `cosign signing-config create` with no services: `{"mediaType":"application/vnd.dev.sigstore.signingconfig.v0.2+json","rekorTlogConfig":{},"tsaConfig":{}}`, a signing config with no transparency log.
- `sign-local` signs with `--signing-config scripts/cosign/signing-config-local.json`, by digest. Resolve the digest with `docker inspect --format '{{index .RepoDigests 0}}'` after the push.
- `make verify` keeps `--insecure-ignore-tlog`, which works unchanged in v3 (spike).
- Local signing uses the bundle format from phase 1 on. Local signatures never reach consumers, and the deprecated flags stay out of developer paths.

**Phase 2 — sign twice.**
- `FORGE_SIGN_FORMATS="legacy bundle"`: the helper runs the legacy pass, then a default v3 pass, for both the signature and both attestations. The spike showed one digest can carry both, and v2.4.3, v2.6.6 and v3 all verify it.
- README: under the unchanged verify command, replace "Requires `cosign` **v2.x**" with "Requires cosign **v2.6.5+ or v3**".

**Phase 3 — bundle only.**
- `FORGE_SIGN_FORMATS="bundle"`, and drop the deprecated flags from the helper.
- Renew the `memory/supply-chain.md` review note: a new date about 6 months out, and fix the "any consumer CLI ≥ v2.4 can verify" claim.
- Update CAPABILITIES for the NEW/EXT CAPs.

**Tests.**
- New `tests/acceptance/test_FG_107_cosign-v3-migration.sh` (red at phase 1 start):
  1. static: every cosign pin is the same `v3.x.y` and no `v2.x` remains; this also widens the FG-041 grep to `scripts/*.py`.
  2. static: the helper exists, rejects tag references, and its `FORGE_SIGN_FORMATS` matches the flags it passes.
  3. local: `make sign-local && make verify` on the installed cosign, with no "uses a tag" warning.
  4. network, skippable offline like FG-006 §6: list a published canary digest's tags and check them against the phase's expected tag set; verify with every cosign binary available in `FG_107_VERIFIERS`.
- `test_FG_041`: `EXPECTED_PIN` → the v3 pin. Its section 1 grep already covers workflows, `scripts/*.sh` and `Makefile`.
- `test_FG_001`'s `cosign download attestation` already works against both formats (spike), so it stays as is.

## Alternatives rejected

- **Stay on v2 until v2 EOL.** v2 is still patched, but v3 is where fixes land first (GHSA-wfqv-66vq-46rm is v3-only already), the main consumer is on v3, and the legacy format is deprecated inside v3. Waiting turns a planned three-step migration into a rushed one.
- **Big-bang switch to the bundle format in one PR.** The spike showed v2.4.3 fails with `no signatures found` on bundle-only digests. Without a dual-format window, any consumer below v2.6.5 breaks the next morning when the 03:00 cron publishes.
- **Dual-format forever.** It doubles signing calls and registry artifacts per digest, and depends on deprecated flags that a future v3 release will drop. Dual format is a transition tool, not an end state.
- **Keep `make sign-local` on v2 while CI moves to v3.** Local verify would then test a different binary and format than consumers see; FG-001's local loop exists to catch exactly that.
- **Re-sign historic digests in the bundle format.** Pointless: every verifier still reads their legacy signatures, and touching old digests risks rate limits and log noise for no consumer gain.

## Breaking changes

- **Phase 1:** none. Registry artifacts are byte-for-byte the same shape as today.
- **Phase 2:** none. Artifacts are only added.
- **Phase 3:** consumers verifying new digests with cosign older than v2.6.5 get `no signatures found`, a hard failure. Migration path:
  1. The README states the floor from phase 2 on, at least 90 days before.
  2. Homelab is already on v3.1.6.
  3. Before merging phase 3, confirm homelab and Beaconry run ≥ v2.6.5.
  4. Delete or update `~/git/homelab-main`, a stale checkout pinning v2.4.3/v2.6.5.
  5. Add a CHANGELOG entry under a "Breaking" note in the phase 3 release.

The verify command, identity regex and OIDC issuer don't change in any phase.

## Merge plan

Standard gates per `memory/workflow.md § Blocking gates` for each phase PR; no gate is waived.
- Phases 1 and 2 also need a green `ci-branch` acceptance aggregate with the new FG-107 test.
- Phase 3 also needs:
  - the 90-day clock satisfied: the date of phase 2's first publish is recorded in this plan;
  - a green phase 2 canary record (below).

Before each merge, run `test_FG_107` §4 with `FG_107_VERIFIERS` pointing at v2.4.3, v2.6.6 and the v3 pin.

## Rollout plan

Each phase:
1. Merge to `dev`.
2. `make release-prep BUMP=patch` PR, then `ci-release` once the dev-HEAD run is green.
3. Canary: `gh workflow run build.yml -f images=<one small leaf image>` against `main`.
4. Run `test_FG_107` §4 against the canary digest.
5. The next 03:00 UTC cron publishes the full fleet; the nightly `verify-published` matrix confirms every digest.

If the canary fails:
- revert the phase PR and release again;
- the failing digest keeps whatever signatures it got, and the next cron re-signs a fresh digest with the reverted pipeline.

Phase 2 canary must also record:
- whether GHCR served the bundle via the referrers API or the `sha256-<digest>` fallback tag;
- that v2.6.6 verifies the **keyless** bundle, not just a key-signed one (Rekor v2 trust-root question);
- that `cosign download attestation` succeeds with no registry login.

If v2.6.6 fails the keyless check, the floor becomes v3: extend phase 2 and update the README before phase 3.

## Spike record (2026-12-21, local, key-signed, `localhost:5555`)

| Check | Result |
|---|---|
| v3.1.3 `sign-local` with current flags | ❌ `--tlog-upload=false is not supported with --signing-config` |
| v3.1.3 sign with `--use-signing-config=false --tlog-upload=false` | ✅ (tag warning only) |
| v3.1.3 sign with tlog-less signing config (bundle format) | ✅ stored as `sha256-<digest>` tag (local registry has no referrers API: 404) |
| verify bundle-format sig: v2.4.3 / v2.6.5 / v2.6.6 / v3.1.3 | ❌ / ✅ / ✅ / ✅ |
| `verify-attestation` + `download attestation` on bundle format: v2.4.3 / v2.6.6 / v3.1.3 | ❌ / ✅ / ✅ |
| v3.1.3 sign + attest with `--new-bundle-format=false --use-signing-config=false` | ✅ writes `.sig` + `.att`; v2.4.3 verifies both |
| legacy + bundle on one digest: v2.4.3 / v2.6.6 / v3.1.3 | ✅ / ✅ / ✅ |
| keyless verify of published `hermes-app-trixie:1.0.8` (v2-signed) with v3.1.3 | ✅ |
| `gcr.io/projectsigstore/cosign:v3.1.6` binary path | `/ko-app/cosign` ✅ |

Not covered by the spike: keyless (Fulcio/Rekor) signing with v3, GHCR's referrers support, and Rekor v2 entries. Those are the phase 1 and phase 2 canaries.

## Shipping evidence

Filled at pre-ship audit (step 6a). One row per Gherkin scenario + one per CAP delivered.

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: One cosign v3 pin everywhere (phase 1) | `tests/acceptance/test_FG_107_cosign-v3-migration.sh` §1 + `test_FG_041` | ⚠️ |
| Scenario: Binary swap leaves the published format unchanged (phase 1) | `test_FG_107` §4 (phase `legacy`) + canary record | ⚠️ |
| Scenario: Local signing works on v3 | `test_FG_107` §3 | ⚠️ |
| Scenario: Dual-format signatures during the transition (phase 2) | `test_FG_107` §4 (phase `legacy bundle`) + canary record | ⚠️ |
| Scenario: Bundle-only signatures after the transition (phase 3) | `test_FG_107` §4 (phase `bundle`) | ⚠️ |
| Scenario: Review gate renewed | `test_FG_041` §2–3 + `test_FG_107` §1 | ⚠️ |
| CAP `sign.dual-format-transition` (NEW) | `test_FG_107` §2 + §4 + `docs/specs/CAPABILITIES.md` | ⚠️ |
| CAP `sign.sigstore-bundle-format` (NEW) | `test_FG_107` §4 + `docs/specs/CAPABILITIES.md` | ⚠️ |
| CAP `sign.cosign-keyless-oidc` (EXT) | `test_FG_107` §1 + §4 | ⚠️ |
| CAP `sign.cosign-local-dev` (EXT) | `test_FG_107` §3 | ⚠️ |
| CAP `ci.cosign-pin-drift-gate` (EXT) | `test_FG_041` + `test_FG_107` §1 | ⚠️ |
| CAP `verify.consumer-cmd` (EXT) | `test_FG_107` §4 + README floor check in §2 | ⚠️ |
