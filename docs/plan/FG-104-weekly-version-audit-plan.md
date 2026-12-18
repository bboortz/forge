# FG-104 — Plan: Weekly version audit

**Story**: [`docs/stories/FG-104-weekly-version-audit.md`](../stories/FG-104-weekly-version-audit.md)
**Status**: in-progress
**Branch**: `feat/FG-104-weekly-version-audit`

## Design delta

**`scripts/check-upstream-versions.py`** (`make check-versions`). One
`PINS` registry; each entry names:

- the owning file and an extraction regex (the repo stays the single source
  of truth, with no duplicated version list);
- the upstream source: GitHub releases, Docker Hub tags with a tag regex,
  PyPI, or ziglang.org;
- a track: `major` (same major, or same `0.x` line) or `line` (Docker Hub
  release lines, where the tag floats inside the line);
- optional OSV coordinates, an upstream repo for GitHub advisories, and an
  `accepted` map.

Status precedence: vulnerable > behind > major-available > ok. Exit 1 on
vulnerable, behind or error. Special cases are encoded, not hand-waved:

- Node LTS is even majors only; Ubuntu LTS is even-year `.04`.
- Go is `behind` once two lines behind, because upstream supports two
  minors.
- hermes' CalVer→semver switch, and its Docker tag ≠ pip version (OSV is
  queried with `pyproject.toml` at the tag).

`--fixture` makes every classification path testable offline; `--list` is
offline.

**`scripts/scan-published.sh`** (`make scan-published`). Walks
`discover-images.sh` and runs the existing `scan-regression.py` with
`REGISTRY=ghcr.io/bboortz`, with N-way parallelism. In CI it prunes each
image after its scan (`SCAN_PUBLISHED_PRUNE=1`). It prints a per-image
markdown list of unaccepted CRITICALs. It reuses FG-019's baseline and
waiver semantics unchanged.

**`.github/workflows/version-audit.yml`**. Monday 05:00 UTC plus dispatch.
It runs both targets, writes a step summary, and opens one `version-audit`
issue or comments on the open one; the job fails when either target fails.
It is report-only: no repo writes, no merge blocking.

**Runbook** `docs/specs/version-audit.md`: the triage decision tree used
on 2026-12-18 (Debian tracker → trixie-security → sid-pin criteria → waiver
vs baseline → upstream-vendored deps) plus the known false-positive shapes.

## Alternatives rejected

- **Widen dependabot `docker` to `images/**`.** dependabot-automerge merges
  "minor" bumps, and `python:3.14→3.15` or `golang:1.27→1.28` parse as minor
  but are fleet-wide decisions. dependabot also can't see the multi-file
  pin sites (tests, conformance allowlists, PROMISES banners), so its PRs
  would be red. And `.github/dependabot.yml` is Shepherd-managed (SH-011).
  The no-op entry is documented in the runbook instead.
- **Renovate.** A new external app and config surface for what a 300-line
  script plus the existing gate does. It also can't express Forge's track
  rules without custom managers per pin.
- **Fold the published-fleet scan into ci-nightly.** Nightly is a merge
  signal (shepherd reads its colour). Upstream CVEs landing on unchanged
  images are not regressions of `dev`, so they'd turn nightly red for reasons
  no commit can fix that day. A weekly report-and-issue cadence matches how
  the findings get triaged.
- **Auto-open bump PRs.** Every bump needs a build, smokes and an
  operator-facing change note (node_exporter metric changes, hermes state
  migration). The audit reports; the bump is a reviewed PR.

## Breaking changes

None. No image, tag, attestation or verify-command change.

## Merge plan

`make test-fast` plus `test_FG_104` (offline sections) in CI. actionlint and
yamllint cover the new workflow.

## Rollout plan

Merge to `dev`, then ci-release to `main`. The first scheduled run is the
next Monday 05:00 UTC; dispatch once right after merge to seed the issue.
Expected first-run findings until the paired PRs merge: cosign (#268),
hermes (#270), routine pins (#271), and the Debian-unfixed CVE acceptances
(#269).

## Shipping evidence

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: every hand-maintained pin is registered | `tests/acceptance/test_FG_104_weekly-version-audit.sh` §1–§2 | ✅ |
| Scenario: an up-to-date fleet passes | §3 | ✅ |
| Scenario: a newer release in the same track fails as behind | §4 | ✅ |
| Scenario: a newer line only is informational | §5 | ✅ |
| Scenario: an advisory on the pinned version fails as vulnerable | §6 | ✅ |
| Scenario: the published fleet is gated | §7 | ✅ |
| Scenario: the audit runs weekly and reports through an issue | §8 | ✅ |
| Scenario: the triage runbook exists and is linked | §9 | ✅ |
| CAP `ci.version-audit-pins` | §1–§6 + `docs/specs/CAPABILITIES.md#civersion-audit-pins` | ✅ |
| CAP `ci.scan-published-fleet` | §7 + `docs/specs/CAPABILITIES.md#ciscan-published-fleet` | ✅ |
| CAP `ci.weekly-version-audit` | §8–§9 + `docs/specs/CAPABILITIES.md#ciweekly-version-audit` | ✅ |
| Live run, check-versions (2026-12-18, pre-merge base) | flags cosign + hermes `vulnerable`, 7 `behind`, 5 `major-available`, matching the manual audit | ✅ |
| Live run, scan-published (filtered) | `mirror/syft` + `base/alpine-3` ok; `builder/zig-trixie` FAIL rendered with CVE list | ✅ |
