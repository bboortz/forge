---
id: FG-107
slug: cosign-v3-migration
status: ready           # draft → ready → in-progress → shipped
owner: bboortz
created: 2026-12-21
---

# FG-107 — Migrate signing and verifying from cosign v2 to v3, staged so no consumer breaks

Forge signs every published digest with cosign v2.6.6. The v3 move was deferred to the review on 2027-05-17 (`memory/supply-chain.md`), and two things have changed since then.

- The main consumer already moved. Homelab verifies every forge image with cosign **v3.1.6** (HL-015, `ansible/inventory/group_vars/all/cosign.yml`), and the 2026-12-21 paperclip deploy verified `paperclip-full-trixie`, `postgres-slim-trixie` and `nginx-scratch-trixie` with it.
- The v2 line keeps losing ground. One advisory is already fixed only in v3: GHSA-wfqv-66vq-46rm, LOW, fixed in 3.0.5, currently accepted in `scripts/check-upstream-versions.py`. Pacman ships `cosign` 3.1.3, so workstations drift to v3 by default, and v3 deprecates the legacy signature format (`--new-bundle-format` is marked "this will be the only supported format in future versions").

A local spike on 2026-12-21 measured the facts this story relies on. It used a key-signed throwaway image in the `localhost:5555` registry, with cosign v2.4.3, v2.6.5, v2.6.6 and v3.1.3.

| Signed with | Stored as | v2.4.3 verify | v2.6.5 / v2.6.6 verify | v3 verify |
|---|---|---|---|---|
| v3, default bundle format | `sha256-<digest>` (OCI 1.1 referrers fallback tag; no `.sig`/`.att`) | ❌ `no signatures found` | ✅ (also `verify-attestation`, `download attestation`) | ✅ |
| v3, `--new-bundle-format=false --use-signing-config=false` | `sha256-<digest>.sig` / `.att`, as today | ✅ | ✅ | ✅ |
| both of the above on the same digest | both tag sets | ✅ | ✅ | ✅ |

Also measured:
- `make sign-local` fails on v3 exactly as written: `--tlog-upload=false is not supported with --signing-config or --use-signing-config`. A signing config without a transparency log (`cosign signing-config create` with no services) replaces the flag.
- `gcr.io/projectsigstore/cosign:v3.1.6` still ships the binary at `/ko-app/cosign`, so `scripts/install-tool-from-docker.sh` keeps working.

The spike also corrects `memory/supply-chain.md`, which claims "any consumer CLI ≥ v2.4 can verify". That's true for today's legacy signatures, but v2.4.x cannot verify v3-format signatures. The real floor for the v3 format is v2.6.5.

## 9 canonical answers

1. **Who** — The Forge maintainer, who runs the signing pipeline. Downstream consumers who run `cosign verify` on forge digests: homelab Ansible (v3.1.6), Beaconry, and anyone following the README with whatever cosign they have installed.
2. **When** —
   - Phase 1 can start now.
   - Phase 3, the format switch, happens no earlier than 90 days after phase 2 is published. That matches the transition rule for verify-contract changes in `memory/supply-chain.md`.
   - Started by 2027-02-15, phase 3 falls on the existing 2027-05-17 review date.
3. **What success looks like** —
   - CI and local tooling run one pinned cosign v3 release.
   - Every published digest verifies with cosign v2.6.5+ and v3 using the unchanged README command.
   - Attestations (`cyclonedx`, `vuln`) download and verify with both.
   - `make sign-local` and `make verify` pass on v3.
   - No v2 pin is left anywhere in the repo.
4. **Urgency** — Quality-of-life, with security upkeep. No current CVE forces it: v2.6.6 is fully patched for its line, and the single v3-only fix is LOW. The forcing function is the deprecation of the legacy format inside v3. The longer we wait, the more likely a v3 release we need drops the flag phase 1 depends on.
5. **Happy path** —
   - **Phase 1 (binary swap, format unchanged)**
     - Pin cosign v3 (the latest v3.1.x at implementation, v3.1.7 on 2026-12-21) in `build.yml`, `ci-branch.yml`, `ci-nightly.yml`, `Makefile` `tools` and `scripts/check-upstream-versions.py`.
     - CI signs and attests with `--new-bundle-format=false --use-signing-config=false`, so the registry keeps the `.sig`/`.att` tags.
     - `make sign-local` signs by digest with a committed tlog-less signing config.
     - A dispatched single-image `build.yml` canary proves keyless signing still works on the legacy path.
   - **Phase 2 (dual format)**
     - CI signs and attests every digest twice: legacy format, then bundle format.
     - README states the verifier floor: v2.6.5+ or v3.
     - The 90-day clock starts at the first publish.
     - The same canary proves GHCR accepts the bundle-format artifact (referrers API or `sha256-<digest>` fallback tag), and that v2.6.6 verifies the keyless bundle, including any Rekor v2 entry.
   - **Phase 3 (bundle only)**
     - Drop the legacy signing pass and its flags.
     - Renew the review date.
     - Update `memory/supply-chain.md`, CAPABILITIES and the FG-041 pin gate.
6. **Edge cases / failure modes** —
   - **Old verifiers in the wild.** v2.4.x and older can't see bundle-format signatures; phase 2's dual format covers them until phase 3. After phase 3, `homelab-main` (a stale checkout pinning v2.4.3/v2.6.5) or any external consumer below v2.6.5 fails closed with `no signatures found`. That is a hard verify failure, not a silent pass.
   - **Keyless signing via the v3 default signing config may write Rekor v2 entries.** Verifiers must hold a trusted root that knows Rekor v2. The phase 2 canary must prove v2.6.6 verifies a CI-signed bundle; if not, the floor rises to v3 and phase 2 lasts longer.
   - **GHCR may not support the OCI 1.1 referrers API.** cosign then falls back to the `sha256-<digest>` tag. Both work for cosign, but GHCR's package UI and retention policies treat the extra tag differently. Check it doesn't trip `verify-published.sh` or the nightly published-image matrix.
   - **The legacy flags disappear in a later v3 release before phase 3 lands.** Phases 1–2 pin the exact v3 release and must not bump past one that drops `--new-bundle-format=false`. The bump procedure checks this.
   - **Beaconry links to forge scan attestations by digest** (`memory/design-decisions.md § Beaconry integration`). Bundle-format attestations must stay fetchable unauthenticated by digest. Phase 2 checks this with `cosign download attestation` against GHCR, unauthenticated.
   - **Signing time roughly doubles in phase 2**, with two signing passes and four attests per digest. That adds about 10 s per image across the matrix, well inside the daily cron budget.
7. **Out of scope** —
   - Changing the signing identity (workflow path or repo); the FG-094 regex stays as it is.
   - SLSA provenance predicates.
   - Air-gapped verification.
   - Re-signing old digests in the bundle format. Old digests keep their legacy signatures, which every verifier still reads.
   - Bumping homelab's own cosign pin; that's homelab's HL track.
8. **How we know it's done** — see Gherkin below.
9. **Capabilities delivered or extended** —

   - NEW `sign.dual-format-transition` — while a signature-format change is in transition, every published digest carries both the legacy (`.sig`/`.att`) and the Sigstore-bundle signature and attestations, so old and new verifiers both pass
   - NEW `sign.sigstore-bundle-format` — signatures and attestations are published in the Sigstore bundle format (v0.3), cosign v3's default
   - EXT `sign.cosign-keyless-oidc` — the signer binary moves to the cosign v3 line
   - EXT `sign.cosign-local-dev` — `make sign-local` signs by digest with a committed tlog-less signing config instead of the removed `--tlog-upload=false`
   - EXT `ci.cosign-pin-drift-gate` — the pin gate tracks a v3 release and a renewed review date; no v2 reference may remain
   - EXT `verify.consumer-cmd` — the README states the verifier floor (v2.6.5+ or v3) next to the unchanged verify command

## Gherkin acceptance

```
Scenario: One cosign v3 pin everywhere (phase 1)
  Given the workflows, Makefile and scripts/check-upstream-versions.py
  When the pin gate collects every cosign version reference
  Then all of them name the same v3.x.y release
   And no reference to a v2.x cosign release remains
   And the version audit tracks Go module github.com/sigstore/cosign/v3

Scenario: Binary swap leaves the published format unchanged (phase 1)
  Given an image published by build.yml with the v3 pin
  When its registry tags are listed
  Then sha256-<digest>.sig and sha256-<digest>.att exist
   And cosign v2.4.3, v2.6.6 and the pinned v3 each verify it with the README command

Scenario: Local signing works on v3
  Given cosign v3 on the workstation and the committed tlog-less signing config
  When the maintainer runs make sign-local and make verify
  Then both exit 0
   And sign-local signs a digest reference, not a tag (no "uses a tag" warning)

Scenario: Dual-format signatures during the transition (phase 2)
  Given an image published by build.yml in phase 2
  When cosign v2.4.3, v2.6.6 and the pinned v3 run the README verify command
  Then all three exit 0
   And cosign download attestation --predicate-type cyclonedx and --predicate-type vuln succeed unauthenticated against GHCR

Scenario: Bundle-only signatures after the transition (phase 3)
  Given an image published by build.yml in phase 3, at least 90 days after phase 2's first publish
  When cosign v2.6.6 and the pinned v3 run the README verify command
  Then both exit 0
   And no sha256-<digest>.sig tag was written for that digest
   And the README names the verifier floor v2.6.5

Scenario: Review gate renewed
  Given memory/supply-chain.md after phase 3
  When the FG-041 pin gate runs
  Then the review date is in the future
   And the note no longer claims v2.4 can verify every forge signature
```

## References

- Plan: `docs/plan/FG-107-cosign-v3-migration-plan.md`
- Red test: `tests/acceptance/test_FG_107_cosign-v3-migration.sh` (written in phase 1)
- Prior art: FG-041 (pin + drift gate), FG-094 (identity regex), homelab HL-015 (verifier v3.1.6)
- Capabilities: see `docs/specs/CAPABILITIES.md`
