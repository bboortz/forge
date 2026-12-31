---
id: FG-111
slug: paperclip-prune-and-version
status: shipped         # draft → ready → in-progress → shipped
owner: bboortz
created: 2026-12-30
---

# FG-111 — Paperclip images without build tools and with their real version

Homelab's nightly scan reports CVEs for `paperclip-full-trixie` that do not belong to it. The image
still ships storybook, turbo, playwright and an old vite, although the prune step was fixed on
2026-12-18. It also calls itself 0.3.1, so scanners report advisories that Paperclip fixed long ago.

## 9 canonical answers

1. **Who** — Homelab operator who reads the scan of `paperclip-full-trixie`; Forge maintainer.
2. **When** — Every scan of a published paperclip image, and every daily rebuild.
3. **What success looks like** — No build tools on disk or in the SBOM, and the image, its SBOM and
   the running server name the release they were built from.
4. **Urgency** — Correctness. The leftovers are not used at runtime, but they hide real findings.
5. **Happy path** — Daily build → prune deletes the dev packages → the release number is written →
   SBOM and scan see only what runs → homelab pulls the image.
6. **Edge cases / failure modes** —
   - pnpm reports a finished prune while the files are still there: the build guard checks files.
   - A package is both a dev and a runtime dependency (esbuild through `tsx`,
     vitest as an optional peer of better-auth): it stays.
   - Upstream renames its version placeholder: it is read from `server/package.json`, not fixed.
7. **Out of scope** — CVEs in packages Paperclip needs at runtime; a smaller package set for the
   agent CLIs; mongodb in uptime-kuma (#267).
8. **How we know it's done** — see Gherkin below.
9. **Capabilities delivered or extended** —

   - EXT `image.paperclip-slim` — production dependencies only, real release number
   - EXT `image.paperclip-full` — the same

## Gherkin acceptance

```
Scenario: build tools are gone
  Given a built paperclip-slim-trixie or paperclip-full-trixie
  When its files and its SBOM are searched for storybook, turbo and @playwright/test
  Then nothing is found

Scenario: a prune that leaves files behind fails the build
  Given pnpm unlinks dev packages but keeps their files
  When the image is built
  Then the build stops and names the packages

Scenario: the image names its release
  Given a built image of Paperclip release vX
  When server/package.json, cli/package.json and .paperclip-build-version are read
  Then all three say X
   And the running server reports X
```

## References

- Plan: `docs/plan/FG-111-paperclip-prune-and-version-plan.md`
- Red test: `tests/acceptance/test_FG_111_paperclip-prune-and-version.sh`
- Capabilities: see `docs/specs/CAPABILITIES.md`
- First half of the fix: `f0eb65c` (issue #274)
