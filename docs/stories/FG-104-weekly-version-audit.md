---
id: FG-104
slug: weekly-version-audit
status: in-progress        # draft → ready → in-progress → shipped
owner: bboortz
created: 2026-12-18
---

# FG-104 — Weekly version audit: pins vs upstream + advisories, and the CVE gate over every published image

For the Forge maintainer: "are all images and all software up to date and
secure?" becomes a weekly automated answer instead of an ad-hoc investigation.
The 2026-12-18 manual audit found two security-relevant pins nobody had seen:
cosign v2.6.5 (2 MEDIUM GHSAs fixed in v2.6.6) and hermes-agent 0.20.1 (2 HIGH
and 1 MEDIUM GHSA, including host shell execution through the gateway). It
also found **29 of 50 published images** red on the FG-019 scan-regression
gate. The nightly only exercises that gate inside a few acceptance tests
against fresh local builds, so the published fleet went unchecked. FG-104
encodes the same audit as code and runs it every Monday.

## 9 canonical answers

1. **Who** — the Forge maintainer (triages the weekly issue); security
   engineers and auditors (evidence that pins and published digests are
   checked on a cadence).
2. **When** — weekly cron, Monday 05:00 UTC (two hours after the 03:00
   publish), plus `workflow_dispatch` and local `make check-versions` /
   `make scan-published`.
3. **What success looks like** — one `version-audit` issue lists every pin
   that is `vulnerable` or `behind`, and every published image with an
   unaccepted CRITICAL. A clean week stays green with no issue noise.
   Pins that only have a newer *line* (Node LTS, Python 3.x, Postgres
   major, Ubuntu LTS) are reported but never fail.
4. **Urgency** — security-critical. The two security pins above sat
   unnoticed for 2 weeks (cosign) and 4 months (hermes).
5. **Happy path** —
   1. The cron runs `make check-versions`: each pin is read from the file
      that owns it and compared with upstream releases in its track, and
      OSV plus the upstream repo's GitHub advisories are queried for the
      pinned version.
   2. It runs `make scan-published`: scan-regression against each published
      GHCR digest, deleting each image after its scan to save runner disk.
   3. Both green: job green. Otherwise it opens the issue (or comments on
      the open one) with both reports and the triage runbook link.
   4. The maintainer follows `docs/specs/version-audit.md`.
6. **Edge cases / failure modes** —
   - OSV lags GitHub advisories. On 2026-12-18 the cosign GHSAs were on
     GitHub only, so both sources are queried.
   - An advisory that is unfixable on our track (cosign GHSA-wfqv: v3-only
     fix) needs an explicit `accepted` entry with a reason, or the audit
     stays red forever.
   - Upstream versioning changes: hermes moved from CalVer to semver, and
     its Docker tag differs from the pip version OSV keys on.
   - Floating lines with an upstream support window: Go supports the two
     newest minors, so a pinned line two behind is `behind`, not just
     `major-available`.
   - Disk: the 50 published images do not fit on a runner at once.
   - Upstream API rate limits: `GITHUB_TOKEN` is forwarded.
7. **Out of scope** — auto-bump PRs (the audit reports; humans or Claude
   bump with a build and smoke run); widening dependabot `docker` (see the
   plan); floating references (the daily `--pull` covers them); GitHub
   Actions SHAs (dependabot `github-actions`).
8. **How we know it's done** — Gherkin below; `test_FG_104` green.
9. **Capabilities delivered or extended** —
   - NEW `ci.version-audit-pins` — declarative pin registry plus track-aware
     freshness and dual-source advisory check (`make check-versions`).
   - NEW `ci.scan-published-fleet` — scan-regression gate over every
     published digest (`make scan-published`).
   - NEW `ci.weekly-version-audit` — weekly workflow and the
     `version-audit` issue, with the triage runbook.

## Gherkin acceptance

```
Scenario: every hand-maintained pin is registered
  Given scripts/check-upstream-versions.py --list
  Then cosign, hadolint, terraform, node_exporter, gosu, zig, hermes-agent,
       golang, node, python, postgres, php, nextcloud, ubuntu and every
       github-runner-noble pip pin appear with a non-empty current value
   And cosign's value equals test_FG_041's EXPECTED_PIN

Scenario: an up-to-date fleet passes
  Given a fixture where every pin's upstream equals its current value
  Then check-versions exits 0

Scenario: a newer release in the same track fails as behind
  Given cosign upstream offers 2.99.0 and 3.9.9
  Then check-versions exits 1 and reports cosign behind → 2.99.0 (v3 ignored)

Scenario: a newer line only is informational
  Given node upstream offers 98 and 99
  Then check-versions exits 0 and reports node major-available → 98 (even LTS)

Scenario: an advisory on the pinned version fails as vulnerable
  Given hermes-agent has advisory GHSA-test-0000-0000
  Then check-versions exits 1 and names the advisory

Scenario: the published fleet is gated
  Given scripts/scan-published.sh --dry-run
  Then it lists exactly the images discover-images.sh publishes

Scenario: the audit runs weekly and reports through an issue
  Given .github/workflows/version-audit.yml
  Then it has a weekly cron and workflow_dispatch, runs make check-versions
       and make scan-published, has issues: write, labels version-audit,
       and pins every action to a full SHA

Scenario: the triage runbook exists and is linked
  Then docs/specs/version-audit.md exists and is referenced from
       memory/supply-chain.md and docs/specs/docs-structure.md
```
