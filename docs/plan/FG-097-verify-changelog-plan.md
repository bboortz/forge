# FG-097 — Plan: adopt shepherd SH-063 `verify-changelog`

**Story**: [`docs/stories/FG-097-verify-changelog.md`](../stories/FG-097-verify-changelog.md) — mirrors the shepherd-side [SH-063](https://github.com/bboortz/shepherd/blob/main/docs/stories/SH-063-verify-changelog.md)
**Status**: ready
**Branch**: `feat/FG-097-verify-changelog`

## Design delta

Forge gains a new fleet-canonical CHANGELOG freshness gate. Shepherd's `scripts/verify-changelog.sh` is copied byte-identical (fleet convention — the script is the contract) and wired into `check-docs` as a fifth sibling delegate. Forge also gains its first `CHANGELOG.md`, seeded from `docs/stories/FG-*.md`'s shipped-story history.

- `scripts/verify-changelog.sh` — byte-identical copy from shepherd (chmod +x).
- `.PHONY: … verify-changelog` — declared alongside the existing verify-* family.
- `verify-changelog:` target — one-line recipe shelling out to the script (`@sh scripts/verify-changelog.sh`).
- `check-docs:` — gains `verify-changelog` as a fifth sibling prerequisite.
- `CHANGELOG.md` — new file. Keep-a-Changelog format; forge's `## [Unreleased]` section carries this story's own entry, and a stamped `## [v0.1.19]` backfill section summarizes every `shipped` FG story to date by theme.

Zero changes to the existing drift gates, step targets, workflows, VERSION, or any `PROMISES.yaml`.

## Alternatives rejected

- **Non-byte-identical script with forge-native wording** — deviates from fleet convention; the script IS the contract (SH-063).
- **Bump VERSION as part of this PR** — forge only bumps VERSION at `ci-release` promotion time (see `chore(release): bump VERSION` commit history); the gate accepts an unstamped `## [Unreleased]` section for exactly this reason, so no VERSION bump is needed to pass.
- **Byte-accurate replay of all 97 story diffs into CHANGELOG** — unreadable and not what Keep a Changelog is for; a thematic backfill summary is more useful and still faithful to what shipped.
- **Add `verify-changelog` to `test-fast` directly** — `check-docs` already runs on pre-push + CI (FG-092); adding to `test-fast` would duplicate the delegate.

## Breaking changes

- [ ] Yes
- [x] No — strictly additive. `verify-changelog` is a new target; existing targets unchanged. `check-docs:` grows by one prerequisite. `CHANGELOG.md` is a new file.

## Rollout plan

Merge to `dev`. Forge contributors + agents can immediately use `make verify-changelog` or `make check-docs`. Pre-push hook picks up the extended `check-docs` delegate on next run; next PR triggers `ci-branch` with the same. No downstream notice needed.

## Shipping evidence

| Gherkin scenario | Test assertion | Status |
|---|---|---|
| Script is byte-identical to shepherd's | Section 1 | ✅ |
| `.PHONY` declares verify-changelog | Section 2 | ✅ |
| verify-changelog target exists + dry-run cleanly | Section 3 | ✅ |
| check-docs includes verify-changelog as a fifth sibling | Section 4 | ✅ |
| verify-changelog passes on the current tree | Section 5 | ✅ |
| CAP registered + bidirectional link | Section 6 + `verify-traceability` | ✅ |

Three lenses:

- **Gherkin coverage**: each scenario pinned to a test section. ✅
- **Behaviour symmetry**: shepherd ships the same shape (`verify-changelog` script + Makefile target + CAP); forge's test file mirrors shepherd's / FG-093's with forge-native expectations. The script itself is byte-identical across both. ✅
- **Self-consistency**: no workflow edits, no VERSION bump, no §12-protected files touched. CHANGELOG.md is introduced green in the same PR that introduces the gate. ✅
