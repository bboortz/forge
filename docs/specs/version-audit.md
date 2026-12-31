# Weekly version audit — runbook (FG-104)

Goal: every Forge image and every tool that builds, signs or scans it is
**current and free of known, fixable vulnerabilities**, every week, without
relying on someone remembering to look.

## What runs automatically

`.github/workflows/version-audit.yml`: Monday 05:00 UTC (two hours after the
03:00 publish) and on `workflow_dispatch`. It runs two checks and, if either
fails, opens or comments on the single open issue labelled `version-audit`.

| Check | Command | Fails on |
|---|---|---|
| Pin freshness and advisories | `make check-versions` | `vulnerable`, `behind`, `error` |
| Published-fleet CVE gate | `make scan-published` | any published digest with a CRITICAL not covered by `scan-baseline.json` or a PROMISES waiver |

Both run locally too. `check-versions` needs network; set `GITHUB_TOKEN`
(`GITHUB_TOKEN=$(gh auth token)`) to avoid the 60 req/h API limit.
`scan-published` needs grype and docker; `SCAN_PUBLISHED_FILTER=<ERE>`
scopes it. It fetches the grype DB once before the parallel scans. When
`dev` has bumped an image tag that `main` has not published yet, it scans
`:latest` instead and says so under **scan-published notes**: findings there
are what consumers pull today, and clear once the release ships the bump. A
failure with no CVE list shows the error tail (`- error (no CVE list): …`),
an environment problem to re-run, not a finding.

### What `check-versions` covers

`scripts/check-upstream-versions.py` keeps one registry (`PINS`) of every
version the repo pins **by hand**:

- CI tooling: cosign.
- Tools baked into images: hadolint (CI lints with the same version), terraform, node_exporter, ergo, gosu,
  Zig.
- Parasitic upstream apps: hermes-agent.
- Docker Hub release lines: golang, node, python, postgres, php, nextcloud,
  ubuntu.
- github-runner-noble's pip pins.

| Status | Meaning | Action |
|---|---|---|
| `vulnerable` | OSV or the upstream repo's GitHub advisories hit the pinned version | security `fix/` PR this week |
| `behind` | newer release in the same track (same major; same `0.x` line; Go line out of support) | batch into `chore/upstream-pins-<date>` |
| `major-available` | only a newer line exists (Node LTS, Python 3.x, Postgres major, Ubuntu LTS, PHP 8.x) | IDEAS entry, then a story; never a routine bump |
| `error` | upstream lookup failed | re-run; if persistent, fix the registry entry |

The audit consults both OSV and GitHub advisories because OSV can lag. On
2026-12-18, cosign's 2026-12-03 GHSAs were on GitHub but not yet in OSV.

An advisory that genuinely cannot be fixed on our track goes in the pin's
`accepted={id: reason}` map, with the reason and the event that ends the
acceptance. Example: cosign GHSA-wfqv-66vq-46rm is fixed only in v3, so it
rides the v3 review date.

### What it does not cover

- **Floating references**: `:latest`, empty `*_VERSION` ARGs resolved at
  build time, `debian:trixie-slim`, `alpine:3`, `rust:1`, `anchore/*:latest`.
  The daily `--pull` rebuild keeps these current.
- **GitHub Actions SHAs**: dependabot's `github-actions` ecosystem.
- **dependabot `docker`**: this entry (Shepherd-managed, `directory: "/"`)
  matches no Dockerfile and is a no-op. It is deliberately **not** widened
  to `images/**`. dependabot-automerge merges "minor" bumps, and Docker tag
  lines like `python:3.14`→`3.15` or `golang:1.27`→`1.28` are fleet-wide
  decisions that need a story. `check-versions` reports them as
  `major-available` instead.

## Weekly triage checklist

1. **Read the issue.** Handle `vulnerable` first, then `scan-published`
   failures, then `behind`. Note `major-available` items in
   `docs/plan/IDEAS.md` if they aren't there yet.
2. **`vulnerable`.** Confirm the advisory's scope before acting:
   - Module path: v2 vs v3, and whether it's the same package at all.
   - OS: Go `goos`, Windows-only npm (see `memory/supply-chain.md`).
   - Whether the advisory names our actual version. For hermes, the Docker
     tag differs from the pip version; read `pyproject.toml` at the tag.

   Bump to the newest fixed release in a `fix/<tool>-<ver>-<ghsa>` branch.
3. **`scan-published` failure.** For each CVE, ask in order:
   1. *Is there a fixed version we can reach?* For Debian packages, check
      security-tracker.debian.org. If it's in `trixie` or `trixie-security`,
      the next daily publish picks it up; re-run tomorrow before accepting.
   2. *Fixed only in sid?* Sid-pin only if the package is runtime-relevant
      and sid's version doesn't drag a newer libc/libssl chain (policy in
      `memory/design-decisions.md`). Build-time-only builders: accept
      instead.
   3. *Unfixed upstream, or not reachable?* For a scratch image with
      `absence.os-cves`, first prove the package isn't in the runtime:
      `docker export <img> | tar t | grep <pkg>`. The embedded `/sbom.json`
      lists the **builder stage's** dpkg database. Then add a dated waiver
      (≤3 months) citing the Debian status. Everything else: append the ID to
      `scan-baseline.json` with a note citing the status.
   4. *App-level (npm / pip / Go vendored by upstream)?* Bump our pin if we
      pin it. Otherwise wait for upstream; do not override transitive deps
      (cross-spawn precedent, `memory/supply-chain.md`).
4. **`behind`.** Apply all bumps in one `chore/upstream-pins-<date>` PR.
   Build each touched image, run its smokes and `scan-regression`, and fill
   the CHANGELOG `### Changed` entry with any operator-facing change notes.
   Prefer version *floors* over exact pins in acceptance tests, so the next
   routine bump doesn't need a test edit (`test_FG_085` pattern).
5. **Close the issue** once the next scheduled run (or a dispatched one) is
   green.

## Known false-positive shapes

- **Binary-version matching on scratch images.** grype reads `nginx 1.26.3`
  from the binary and can't see Debian's backports. Check the embedded SBOM
  package revision against the tracker; `1.26.3-3+deb13u12` fixed all 15
  findings on 2026-12-18.
- **Windows-only advisories** on linux-only images: Go `goos=[windows]`, npm
  cross-spawn.
- **Builder-stage SBOM entries** in scratch runtimes: perl and similar,
  present in the builder, absent from the runtime.

## Adding a pin

A new hand-maintained version (a new `ARG FOO_VERSION=1.2.3`, a new
`FROM upstream:<line>`) gets a `Pin(...)` entry in the same PR. Add its name
to the expected-pin list in `tests/acceptance/test_FG_104_weekly-version-audit.sh`
§1, so a missing registry entry fails CI.
