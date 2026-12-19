---
id: FG-105
slug: changelog-stamping
status: shipped         # draft → ready → in-progress → shipped
owner: bboortz
created: 2026-12-19
---

# FG-105 — Stamp CHANGELOG `[Unreleased]` into `[vX.Y.Z]` on every release

CHANGELOG.md's preamble promises that notes "are stamped to `## [vX.Y.Z]` only when `ci-release.yml` promotes `dev` → `main`". Nothing ever did that: from v0.1.20 to v0.1.31 every release left its notes under `## [Unreleased]`, which by 2026-12-19 held 25 entries spanning twelve releases. A maintainer or consumer reading the file can't tell what shipped in which tag. This story makes the stamp a real, enforced step and backfills the twelve missed releases.

## 9 canonical answers

1. **Who** — Forge maintainer cutting a release; consumers / auditors reading CHANGELOG.md to see what a tag contains.
2. **When** — Every release: before `ci-release` is dispatched for `v$(cat VERSION)`.
3. **What success looks like** — Every `v*` tag has a `## [vX.Y.Z] - YYYY-MM-DD` section listing what it shipped; `## [Unreleased]` holds only what is on `dev` but not yet tagged; `ci-release` refuses to tag a version whose notes aren't stamped.
4. **Urgency** — Quality-of-life / correctness of release records (no image or verify change).
5. **Happy path** — `make release-prep BUMP=patch` → VERSION becomes the next semver after the latest `v*` tag, `[Unreleased]` is moved under `## [vX.Y.Z] - <today UTC>` and a fresh empty `[Unreleased]` stays on top → PR `chore/release-prep-X.Y.Z` to `dev` → green CI → dispatch `ci-release` → preflight `check-release` passes → promote + tag.
6. **Edge cases / failure modes** —
   - `ci-release` dispatched without a release-prep PR → preflight fails with "run `make release-prep`".
   - A PR merges after the release-prep PR but before `ci-release` → `[Unreleased]` is non-empty again → preflight fails (its notes would otherwise ship unstamped); re-run release-prep with the next version.
   - `make release-prep` with an empty `[Unreleased]` → fails ("nothing to release").
   - Version already stamped → stamp refuses (no duplicate headings).
   - Why not stamp inside `ci-release`: `dev` and `main` rulesets require a PR and a green "Acceptance aggregate (all green)" on the exact SHA; a bot stamp commit would need a fresh ~40-min acceptance run, breaking ci-release's 15-min SH-014 budget.
7. **Out of scope** — GitHub Releases objects / release notes; compare links in headings; changing the fleet-canonical `scripts/verify-changelog.sh` (byte-identical with shepherd); re-splitting the `[v0.1.19] - Backfill` section.
8. **How we know it's done** — see Gherkin below.
9. **Capabilities delivered or extended** —

   - NEW `ci.changelog-stamping` — `scripts/changelog-stamp.py` (`next-version` / `stamp` / `check-release`) + `make release-prep BUMP=…`; CHANGELOG sections per tag.
   - EXT `ci.release-via-pr` — preflight also asserts `## [v<VERSION>]` is stamped and `[Unreleased]` is empty.

## Gherkin acceptance

```
Scenario: stamp moves Unreleased under a dated version heading
  Given a CHANGELOG with entries under ## [Unreleased]
  When changelog-stamp.py stamp --version 9.9.9 --date 2026-01-02 runs
  Then the file has an empty ## [Unreleased] followed by ## [v9.9.9] - 2026-01-02
   And every former Unreleased entry sits under ## [v9.9.9]

Scenario: stamp refuses an empty Unreleased or an already-stamped version
  Given a CHANGELOG whose ## [Unreleased] has no entries (or already has ## [v9.9.9])
  When changelog-stamp.py stamp --version 9.9.9 runs
  Then it exits non-zero and the file is unchanged

Scenario: next-version derives from the latest v* tag
  Given tags v0.1.9 and v0.1.10
  When next-version --bump patch|minor|major runs
  Then it prints 0.1.11 | 0.2.0 | 1.0.0

Scenario: check-release gates the release
  Given VERSION X
  When ## [vX] is missing, or ## [Unreleased] has entries
  Then check-release exits non-zero
   And with ## [vX] present and Unreleased empty it exits 0

Scenario: ci-release preflight runs check-release
  Given .github/workflows/ci-release.yml
  Then its preflight step calls changelog-stamp.py check-release for v<VERSION>

Scenario: make release-prep wires bump + stamp
  Given the Makefile
  Then target release-prep calls next-version and stamp and writes VERSION

Scenario: history is backfilled
  Given CHANGELOG.md
  Then every v* tag from v0.1.20 onward that shipped notes has a ## [vX.Y.Z] - YYYY-MM-DD heading
   And the preamble describes make release-prep
```

## References

- Plan: `docs/plan/FG-105-changelog-stamping-plan.md`
- Red test: `tests/acceptance/test_FG_105_changelog-stamping.sh`
- Capabilities: see `docs/specs/CAPABILITIES.md`
