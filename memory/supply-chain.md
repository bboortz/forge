*Scan, SBOM, sign, verify — the four acts every Forge image must perform before it's considered published.*

**⚠️ Cosign pin — review due 2027-05-17.** Both CI (`build.yml`) and local (`make sign-local` / `make verify`) are pinned to cosign **v2.6.6** (FG-041 bumped v2.4.3 → v2.6.5 for HIGH [GHSA-fx35-mq7g-6g98](https://github.com/sigstore/cosign/security/advisories/GHSA-fx35-mq7g-6g98); 2026-12-18 renewal → v2.6.6 for MEDIUM GHSA-m887-h3mp-ww97 + GHSA-vv3j-mww7-7h5p. GHSA-8984-84r5-8mvx + GHSA-2x42-5f92-cm4x are v3-bundle-format-only, so v2.6.6 is fully patched). v2.x is actively dual-maintained alongside v3.x — pinning to v2.x latest keeps us in-security with no consumer-side CLI change needed. v3 migration deferred to this review cycle: no concrete trigger (no consumer ask, no v3-only feature we need). v3.1.x reads both v2 and v3 signature formats. Today's legacy-format signatures verify with any consumer CLI ≥ v2.4; v3 bundle-format signatures need ≥ v2.6.5 (v2.4.3 reports `no signatures found`, spike 2026-12-21). Migration staged in FG-107. Re-evaluate on review date OR immediately if: Sigstore announces v2 EOL, a consumer explicitly asks for v3-format sigs, or a HIGH/CRITICAL CVE lands on the pinned v2.x with fix v3-only. FG-041's acceptance test fails CI 7 days before the review date to prevent silent drift (see CAP `ci.cosign-pin-drift-gate`).

## Flow

Weekly (FG-104): `version-audit.yml` runs `make check-versions` (pins vs upstream + OSV/GitHub advisories) and `make scan-published` (gate over every published digest). Triage runbook: `docs/specs/version-audit.md`.

```
build  →  grype scan  →  syft SBOM  →  cosign sign  →  push  →  cosign verify (gate)
```

Every digest the registry serves has:
- A grype scan result attached via `cosign attest --predicate scan.json --type vuln`
- A syft SBOM attached via `cosign attest --predicate sbom.json --type cyclonedx`
- A signature over the digest via `cosign sign` (keyless, OIDC)

## grype scan step

```bash
grype <image>:<tag> -o json --fail-on high > scan.json
```

- `--fail-on high` **does not** gate publish-time scans — nightly builds publish even when scans find issues, because the whole point is to surface what's there. The scan result goes into the attestation; the operator decides.
- `--fail-on high` **does** gate PR builds — a PR that introduces a new HIGH or CRITICAL vs. the previous digest fails the merge check. Baseline: scan of the current `:latest` from GHCR, pulled fresh in CI.
- grype DB is cached in `~/.cache/grype` on the runner. We let grype auto-update per run.

## Go stdlib CVE triage (Debian-packaged Go binaries)

Every compiled Go binary embeds the stdlib it was built against, so grype's Go cataloger reports `stdlib go1.XX.YY` for every Go image.

**FG-046 (shipped 2026-11-10)** eliminated this for Forge-native Go images: `forge-builder-go-trixie` provides a Go-1.27+ toolchain, and cadvisor-slim-trixie + node-exporter-scratch-trixie + alertmanager-scratch-trixie + ipmi-exporter-scratch-trixie + ipmi-exporter-slim-trixie now build from upstream Go source against that base. For these images we control the toolchain — Go stdlib CVE fixes land within 24h of the next forge-builder-go-trixie rebuild (driven by the daily cron re-resolving `golang:1.27-trixie`'s digest). Zero stdlib CRITICALs expected on these images going forward; remaining Go-ecosystem CRITICALs are usually in upstream's vendored deps (`golang.org/x/net`, `golang.org/x/crypto`), fixable by bumping the pinned upstream version.

**prometheus-scratch-trixie remains Debian-packaged** (FG-046 deferral — React UI needs npm build pipeline; see IDEAS.md). Its Go stdlib CVE profile still tracks Debian trixie's toolchain. Fixes land when Debian bumps go1.24.x → next.

Before adding a waiver for a Go CVE on ANY image, **check the GOOS scope** at `https://vuln.go.dev/ID/<GO-id>.json` — look at `.affected[].ecosystem_specific.imports[].goos`:

- Present and includes `"windows"` only (e.g. **GO-2026-6604** affecting `os.Root.Mkdir` Windows junctions) → **FALSE POSITIVE** on our linux/amd64 images. Waive via `PROMISES.yaml`'s `absence.os-cves.waivers` with reason citing the official `goos` declaration.
- Absent or includes linux (e.g. **GO-2026-4337** TLS session resumption, **GO-2026-6612** HTTP/2 flow control) → **REAL** vulnerability if the code path is reachable. For FG-046-migrated images: bump the pinned upstream version (which usually has a newer vendored dep). For prometheus-scratch and any other Debian-packaged Go image: accept in `scan-baseline.json` until Debian's toolchain bumps.

**Waiver template** (shape validated by `scripts/verify-contracts.py`):

```yaml
- id: absence.os-cves
  ...
  waivers:
    - cve: GO-YYYY-NNNN
      reason: "Windows-only Go stdlib CVE (per official Go advisory DB: goos=[windows]; affected symbols live under internal/syscall/windows). Image is linux/amd64 only."
      until: "YYYY-MM-DD"  # 6-12 months out
```

For `-slim` variants that use `scan.nonzero-accepted` instead of `absence.os-cves` (e.g. cadvisor-slim-trixie, ipmi-exporter-slim-trixie), these CVEs flow through `scan-baseline.json` and don't need explicit waiver entries.

**Forge's own scan-regression gate currently uses a dpkg-only SBOM** (see `syft dir:/ --override-default-catalogers dpkg-db-cataloger`) so Go stdlib CVEs are invisible to it. External scanners like Beaconry use the full image scan and will flag them. The waiver mechanism serves two purposes: (1) explicit documentation for operator/auditor inspection; (2) future-proofing if we ever extend forge's SBOM to include Go modules.

## npm cross-spawn Windows-only CVE triage (CVE-2026-137199, 2026-12-08)

`cross-spawn@7.0.6` carries three 2026-11 CVEs. grype keys on the **GHSA** (CVE is its alias) — a `scan-baseline.json` entry must use the GHSA id:

- **CVE-2026-137199 / GHSA-ghv9-86vm-4v8m — Critical**, fixed in 7.1.0
- CVE-2026-137198 / GHSA-m6qr-m48x-3xhh — High, fixed in 7.1.0
- CVE-2026-137197 / GHSA-w3gc-668g-rf8f — High, fixed in 7.1.1

All three are **Windows-only** (cross-spawn's `cmd.exe` batch-file argument escaping). Forge images are linux/amd64+arm64, so the path never runs → **false positives, accepted not fixed** (same rule as the Go `goos=[windows]` section above).

Affected images: none since 2026-12-30. An image that ships 7.0.6 and accepts GHSA-ghv9-86vm-4v8m in its `scan-baseline.json` belongs here, name in bold.

NOT affected: `paperclip-full-trixie` and `paperclip-slim-trixie` (ship only the fixed cross-spawn 7.1.2; checked in both built images 2026-12-30), `uptime-kuma-slim-trixie` (ships the fixed cross-spawn 7.1.2 since v0.2.2: installing the newer mongodb driver, #325, also updated it; checked in the built image 2026-12-30. Images up to v0.2.1 have 7.0.6), `psitransfer-slim-trixie` (frontend build stage only; published image has no cross-spawn, checked 2026-12-21), `prometheus-scratch-trixie` (UI build-stage only; its SBOM is runtime-scoped since 94e0fb0 and the runtime ships no `node_modules`).

Unlike the dpkg-only Go case, these images ship a **full** embedded `/sbom.json` (`syft scan dir:/app/`), so grype's npm matcher surfaces GHSA-ghv9-86vm-4v8m as CRITICAL in Forge's own scan-regression gate. Acceptance is via `scan.nonzero-accepted`: the GHSA lands in `scan-baseline.json` `critical_cves` when the real baseline is generated (`make scan-baseline-update IMAGE_DIR=<image>`) — no PROMISES waiver added (these images carry no `absence.os-cves` promise, and a hand-edited baseline note is overwritten on regen). **Do not bump** — cross-spawn is transitive; the fix arrives when upstream paperclip bumps `@modelcontextprotocol/sdk` to a release pulling cross-spawn ≥7.1.1 and the daily cron re-clones. Re-check if a consumer asks or the dep drops it from the prod tree. `tests/acceptance/test_FG_106_windows-only-npm-cve-triage.sh` fails if these lists drift from the baselines (FG-106).

## syft SBOM step

```bash
syft <image>:<tag> -o cyclonedx-json > sbom.json
```

Output format is CycloneDX JSON (not SPDX, not syft-native). Rationale: CycloneDX is the format Beaconry's hub expects on ingest, and matches most downstream tooling.

**FG-066 — syft is now forge-signed via `mirror/syft`**. Previously the three forge-builders (`forge-builder-{python,go,node}-trixie`) pulled syft directly from Docker Hub via `FROM docker.io/anchore/syft:latest AS syft-src`. FG-066 introduces `ghcr.io/bboortz/mirror/syft:<tag>` as a zero-mod forge-signed mirror; all three builders now `FROM ${SYFT_REF} AS syft-src`. The builders' SBOM-generation path is now forge-signed end-to-end. `_HELPER_UPSTREAM_ALLOWLIST` in `verify-dockerfile-conformance.py` is emptied — no remaining Docker Hub helper pulls in any forge image outside the 6 pre-builders.

## cosign — keyless signing via GHA OIDC

Inside `.github/workflows/build.yml` (daily cron and merge-to-main publish):

```yaml
permissions:
  id-token: write     # OIDC token for keyless signing
  packages: write     # push to GHCR
  contents: read

- uses: sigstore/cosign-installer@v3
- run: |
    cosign sign --yes ${{ env.IMAGE_DIGEST }}
    cosign attest --yes --predicate scan.json --type vuln ${{ env.IMAGE_DIGEST }}
    cosign attest --yes --predicate sbom.json --type cyclonedx ${{ env.IMAGE_DIGEST }}
```

`IMAGE_DIGEST` must be the content-addressable digest (`ghcr.io/.../image@sha256:...`), not the tag. Signing a tag is unsafe — the tag can be moved after signing.

## Downstream verify (the public contract)

```bash
cosign verify \
  --certificate-identity-regexp '^https://github\.com/bboortz/forge/\.github/workflows/build\.yml@refs/heads/.*$' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  ghcr.io/bboortz/<image>:<tag>
```

The identity is a regex over `build.yml@refs/heads/<any-branch>` since FG-094 (previously pinned exact `@refs/heads/main`, which silently stopped matching when SH-029 flipped default to `dev` — scheduled workflows run against the default branch). Since 2026-12-31 the daily run is dispatched on `main`, so new images carry `@refs/heads/main`; older ones keep `dev`. The trust claim is "this workflow file in this repo under GHA OIDC"; the branch suffix was never an attestation.

Two levers that break this if you touch them:
- **Workflow file path**: the `--certificate-identity-regexp` is anchored to `.github/workflows/build.yml`. Moving `build.yml` elsewhere breaks every consumer's verify command.
- **Repository name / owner**: changes the identity URL. Treat `bboortz/forge` as a stable public identifier.

If either must change, run a migration period where the old identity is also valid (sign with both, document both) for at least 90 days. FG-094's regex form absorbs any future default-branch flip without a consumer-side change.

## Local developer flow

`make verify` runs cosign-verify against the just-signed local digest, using the keyless identity derived from the workflow. For out-of-CI testing (no OIDC token), the Makefile has a `make sign-local` target that uses a local cosign key pair under `.cosign/` (gitignored). Local-signed digests are never pushed to `ghcr.io/bboortz/` — only to a local registry.

## Why keyless (not stored keys)

Keyless signing (OIDC → short-lived certificate from Fulcio → signature stored in Rekor) means:
- No long-lived private key sitting in GHA secrets to leak
- Transparency log entry via Rekor is a built-in audit trail
- Verifier identity is bound to the workflow path, not to key custody

Trade-off: offline verification is harder (needs Rekor connectivity by default — can be relaxed with `--insecure-ignore-tlog`, but that defeats the point). Operators who require fully air-gapped verify can fall back to the stored-key path; we do not promise that flow in V1.

## Non-goals (V1)

- SLSA Level 3+ provenance beyond what cosign-attest ships by default. We attach vuln and SBOM predicates; we do not currently publish a separate SLSA provenance predicate. On the roadmap if a user asks.
- In-toto layouts, reproducible builds, source-code attestation. Daily rebuild + public workflow is our transparency story.
