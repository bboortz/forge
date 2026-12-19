# FG-105 — Plan: Stamp CHANGELOG `[Unreleased]` into `[vX.Y.Z]` on every release

**Story**: [`docs/stories/FG-105-changelog-stamping.md`](../stories/FG-105-changelog-stamping.md)
**Status**: shipped
**Branch**: `feat/FG-105-changelog-stamping`

## Design delta

**Stamp in a release-prep PR, gate in ci-release.** `scripts/changelog-stamp.py` gets three subcommands: `next-version --bump patch|minor|major` (next semver after the highest `v*` tag, not after `VERSION`, so an already-bumped but untagged VERSION can't skip a number), `stamp --version X [--date D]` (moves the `[Unreleased]` body under `## [vX] - D`, leaves an empty `[Unreleased]` on top, drops empty `###` subsections, refuses when there is nothing to stamp or the heading already exists), and `check-release --version X` (exit 0 only when `## [vX]` exists and `[Unreleased]` has no entries). `make release-prep BUMP=…` chains next-version → stamp → write VERSION. The maintainer opens that diff as `chore/release-prep-X.Y.Z`.

**ci-release preflight calls `check-release`.** If the notes aren't stamped, or entries landed after the stamp, it fails before the promotion PR opens, with a message that names `make release-prep`.

**VERSION semantics.** VERSION changes only in release-prep. Feature / fix PRs add a CHANGELOG line under `[Unreleased]` and leave VERSION alone. `verify-changelog` (fleet-canonical, untouched) stays green either way: between releases VERSION is the last stamped version.

**One-time backfill.** Each top-level bullet in the old `[Unreleased]` is attributed to the first `v*` tag containing the commit that introduced it: the earlier of `git log --reverse -S'<bullet head>' -- CHANGELOG.md` and `git blame` (pickaxe beats blame when a later merge re-wrapped lines, e.g. `e06d359`). Bullets keep their order and `###` subsection. Bullets no tag contains stay in `[Unreleased]`. Headings use each tag's commit date. The attribution script was a one-off and isn't committed; the result is reviewable in the diff.

## Alternatives rejected

- **Stamp inside `ci-release` with a bot commit to dev.** The `dev` and `main` rulesets require a PR plus "Acceptance aggregate (all green)" on the exact SHA. A stamp commit is a new SHA, so it would need a fresh ~40-min acceptance run, breaking ci-release's 15-min SH-014 budget ("NO new build may start here").
- **Stamp only on `main` after the merge.** `main` also requires the PR flow. And `dev` would keep the unstamped `[Unreleased]`, so the next promotion would conflict or re-list everything.
- **Bump VERSION in every PR (the 0.1.31/0.1.32 practice).** It couples unrelated PRs to release numbering and still never stamped anything. release-prep makes the bump and stamp a single reviewed step.
- **Edit `scripts/verify-changelog.sh` to require stamping.** It's byte-identical to shepherd's (SH-063) and must stay fleet-canonical. The new gate lives in ci-release instead.

## Breaking changes

None for consumers (no image, tag, verify, or attestation change). For maintainers, ci-release now needs a merged release-prep PR first. The old instruction, "bump VERSION in a PR first", becomes "run `make release-prep` in a PR first".

## Merge plan

Standard gates (`memory/workflow.md § Blocking gates`): lint, verify-traceability, verify-changelog, FG-105 + FG-087 + FG-097 acceptance, full matrix on the PR.

## Rollout plan

Merge to `dev`. The next release is the first one to use it: `make release-prep BUMP=patch` → PR → green → `ci-release`. VERSION stays 0.1.32 (untagged) on this PR. release-prep recomputes 0.1.32 from tag v0.1.31 and stamps it.

## Shipping evidence

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: stamp moves Unreleased under a dated version heading | `tests/acceptance/test_FG_105_changelog-stamping.sh` § 1 | ✅ |
| Scenario: stamp refuses an empty Unreleased or an already-stamped version | `tests/acceptance/test_FG_105_changelog-stamping.sh` § 2 | ✅ |
| Scenario: next-version derives from the latest v* tag | `tests/acceptance/test_FG_105_changelog-stamping.sh` § 3 | ✅ |
| Scenario: check-release gates the release | `tests/acceptance/test_FG_105_changelog-stamping.sh` § 4 | ✅ |
| Scenario: ci-release preflight runs check-release | `tests/acceptance/test_FG_105_changelog-stamping.sh` § 5 | ✅ |
| Scenario: make release-prep wires bump + stamp | `tests/acceptance/test_FG_105_changelog-stamping.sh` § 6 | ✅ |
| Scenario: history is backfilled | `tests/acceptance/test_FG_105_changelog-stamping.sh` § 7 | ✅ |
| CAP `ci.changelog-stamping` | test §§ 1-7 + `docs/specs/CAPABILITIES.md#cichangelog-stamping` | ✅ |
| CAP `ci.release-via-pr` (EXT) | test § 5 + `tests/acceptance/test_FG_087_release-via-pr.sh` | ✅ |
| Self-consistency: this PR adds its own `[Unreleased]` entry and leaves VERSION alone | `CHANGELOG.md` `[Unreleased] → Added` | ✅ |
