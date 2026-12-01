---
id: FG-097
slug: verify-changelog
status: ready
owner: @benni
created: 2026-12-01
---

# FG-097 — Fleet-standard `verify-changelog` target + first CHANGELOG.md

Umbrella is in shepherd: [SH-063 verify-changelog](https://github.com/bboortz/shepherd/blob/main/docs/stories/SH-063-verify-changelog.md). This FG-097 is the forge-side ledger entry so the per-repo plan-doc + story-doc + CAP conventions stay intact. Forge adopts the fleet-canonical `scripts/verify-changelog.sh` byte-identical to shepherd's and wires it into `check-docs` as a fifth sibling delegate alongside `verify-traceability`, `verify-sid-pins`, `verify-promises-version-bump`, and `verify-index-status`. Forge had no `CHANGELOG.md` before this PR; one is introduced, seeded from `docs/stories/FG-*.md`'s shipped-story history, using the fleet's unreleased-batching convention (forge is a batching repo, not stamp-per-version).

## 9 canonical answers

1. **Who** — any agent or contributor about to push on forge. Without a CHANGELOG gate, release notes drift silently; this closes that gap for the whole fleet (SH-063).
2. **When** — once per repo, as a script + Makefile + CHANGELOG + test + docs PR. No workflow flip needed; the pre-push hook picks up the new `check-docs` delegate on next run.
3. **What success looks like** — `make verify-changelog` passes on a clean tree; `make check-docs` includes it as a fifth sibling delegate; CHANGELOG.md documents the current VERSION (0.1.19) under `## [Unreleased]` (and a stamped `## [v0.1.19]` backfill section); CAP registered + bidirectionally linked.
4. **Urgency** — correctness + fleet-contract conformance: SH-063 standardized the script across 7 fleet repos; forge was the only repo still missing both the script and a CHANGELOG.md entirely.
5. **Happy path** — merge this PR → `make hook-push` now also runs `verify-changelog` before `check-smart`; `ci-branch` on the next PR runs it too. A missing or stale CHANGELOG entry fails fast with a clear message; bypass via `SKIP_CHANGELOG=1` for emergencies.
6. **Edge cases** — version source is `./VERSION` (forge always has one, per SH-029), falling back to `package.json` (n/a for forge); accepts EITHER a stamped `## [v<VERSION>]` heading OR a non-empty `## [Unreleased]` section — forge is an unreleased-batching repo (notes accrue under Unreleased, stamped only at `ci-release` promotion), so a strict stamped-only rule would false-fail between releases. This PR's CHANGELOG carries both: a stamped `## [v0.1.19]` backfill section (historical) and a live `## [Unreleased]` section (this story's own entry), so the gate passes under either reading and stays green across the next VERSION bump without edits.
7. **Out of scope** — workflow-YAML edits; renaming or deepening the script (it stays byte-identical to shepherd's across the fleet); retroactively back-filling a CHANGELOG entry per historical VERSION bump commit (the backfill section is a readable one-shot summary, not a byte-accurate replay of 97 stories); VERSION bump (forge only bumps VERSION at `ci-release` promotion time, not per feature PR — see `verify-promises-version-bump`, which is unaffected since this PR touches no `PROMISES.yaml`).
8. **How we know it's done** — see Gherkin below.
9. **Capabilities delivered or extended** (shepherd fleet CAP `dev-cycle.verify-changelog` registered locally as a one-dot forge id — see CAPABILITIES.md note):
   - NEW `tier.verify-changelog` — CHANGELOG.md presence/freshness gate; byte-identical script across the fleet.
   - EXT `tier.check-docs` — gains `verify-changelog` as a fifth sibling delegate (CAP entry refreshed in place).

## Gherkin acceptance

```gherkin
Scenario: verify-changelog script is byte-identical to shepherd's
  Given the forge repo at HEAD
  Then  scripts/verify-changelog.sh matches shepherd's scripts/verify-changelog.sh byte-for-byte

Scenario: .PHONY declares verify-changelog
  Given the forge repo at HEAD
  When  the Makefile .PHONY entries are folded to one logical line
  Then  it declares "verify-changelog"

Scenario: verify-changelog target exists and dry-runs cleanly
  Given the forge repo at HEAD
  When  `make -n verify-changelog` is parsed
  Then  exit code is 0
  And   the output references scripts/verify-changelog.sh

Scenario: check-docs includes verify-changelog as a fifth sibling delegate
  Given the forge repo at HEAD
  Then  `check-docs:` in Makefile includes "verify-changelog" as a prerequisite
  And   `make -n check-docs` output references scripts/verify-changelog.sh

Scenario: verify-changelog passes on the current tree
  Given the forge repo at HEAD
  When  `sh ./scripts/verify-changelog.sh` runs
  Then  exit code is 0

Scenario: CAP registered + bidirectionally linked
  Given the forge repo at HEAD
  Then  docs/specs/CAPABILITIES.md contains "### tier.verify-changelog"
  And   the entry points back to tests/acceptance/test_FG_097_verify-changelog.sh
  And   `make verify-traceability` exits 0
```

## References

- Plan: [`docs/plan/FG-097-verify-changelog-plan.md`](../plan/FG-097-verify-changelog-plan.md)
- Red test: [`tests/acceptance/test_FG_097_verify-changelog.sh`](../../tests/acceptance/test_FG_097_verify-changelog.sh)
- Upstream: [SH-063 (shepherd)](https://github.com/bboortz/shepherd/blob/main/docs/stories/SH-063-verify-changelog.md)
- Capabilities: see [`docs/specs/CAPABILITIES.md`](../specs/CAPABILITIES.md)
