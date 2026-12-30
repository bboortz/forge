# FG-111 — Plan: Paperclip images without build tools and with their real version

**Story**: [`docs/stories/FG-111-paperclip-prune-and-version.md`](../stories/FG-111-paperclip-prune-and-version.md)
**Status**: in-progress
**Branch**: `feat/FG-111-paperclip-prune-and-version`

## Design delta

**The prune deletes files.** `pnpm install --prod` only unlinks dev packages. It keeps their files in
`node_modules/.pnpm` for seven days (`modules-cache-max-age`), so the image and its SBOM still had
them. The prune step now sets that age to 0.

**The build guard looks at files.** It stops the build if storybook, turbo or `@playwright/test` is
still on disk. The old guard trusted pnpm's own report.

**The release number is written into the image.** Upstream keeps `0.3.1` as a placeholder in its
repository and replaces it when it publishes to npm. Forge builds from the repository, so the image
named itself 0.3.1. The build now replaces the placeholder with the release it was built from,
before the SBOM is made.

## Alternatives rejected

- **`rm -rf` of named packages** — has to be extended for every new dev tool and can break links.
- **Suppress the CVEs in homelab** — hides real findings in the same packages.
- **Guard on vite and vitest too** — both stay for a reason: runtime packages depend on them.

## Known findings

Measured 2026-12-30 with grype on the SBOM of the full image: 17 → 10 Critical, 184 → 175 High, no
new finding. The 10 are Go findings in the binaries of esbuild (old versions, through drizzle-kit)
and typescript, which stay after the prune.

## Breaking changes

None. Scripts that compare the version string see the real release instead of `0.3.1`.

## Merge plan

Standard gates (`memory/workflow.md § Blocking gates`). None waived.

## Rollout plan

`dev` → `main` → daily build. Homelab pulls the new image with its next paperclip deploy.

## Shipping evidence

`test` = `tests/acceptance/test_FG_111_paperclip-prune-and-version.sh`; smokes are in
`images/paperclip-{slim,full}-trixie/tests/`.

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: build tools are gone | `smoke_no_dev_packages.sh`: slim in test § 2, full in FG-099c, FG-100, FG-101, FG-102 | ✅ |
| Scenario: a prune that leaves files behind fails the build | test § 1 + Dockerfile guard, which stopped a real build on 2026-12-30 | ✅ |
| Scenario: the image names its release | `smoke_release_version.sh` + test § 3 (server says 2026.1221.0) | ✅ |
| CAP `image.paperclip-slim` (EXT) | test + `docs/specs/CAPABILITIES.md` | ✅ |
| CAP `image.paperclip-full` (EXT) | test + `docs/specs/CAPABILITIES.md` | ✅ |
