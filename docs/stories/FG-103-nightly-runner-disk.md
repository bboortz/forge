---
id: FG-103
slug: nightly-runner-disk
status: shipped            # draft → ready → in-progress → shipped
owner: bboortz
created: 2026-12-11
---

# FG-103 — ci-nightly: free runner disk, authenticate GitHub API resolves, fix a racing nginx-alpine probe, make failures diagnosable

For the Forge maintainer (and shepherd's fleet audit, which reads
ci-nightly's colour): `ci-nightly`'s `check-strict` job went red on
2026-12-06 (`1b5226e`), 12-07 (`7338735`), 12-09 and 12-10 (`e8257ad`).
The same `e8257ad` passed on 12-08, so the failures are not a code
regression. There are three distinct causes.

**(A) paperclip-full-trixie, 12-07/09/10.** This is the largest image
(~6.4 GB, FG-099) and the last heavy build of the cold, every-image sweep.
On 12-07/10 the build died after ~11 min and printed only `✗ build
paperclip-full-trixie failed`, because the acceptance test sends build
stdout to `/dev/null`. On 12-09 GHA lost the runner itself at the same
point: no step conclusion and no log. The daily `build.yml` publish builds
the same image on its own runner and stays green. The evidence fits root
disk exhaustion on the shared `ubuntu-latest` runner, and the hidden output
means it cannot be confirmed from the old logs.

**(B) nginx-scratch-alpine, 12-06.** That night paperclip-full passed, and
`test-images` failed on `nginx-scratch-alpine/tests/smoke_serves_http.sh`
in 0.2 s with empty container logs and no message. The ready probe
(`curl -w '%{http_code}' | grep -qE '^[0-9]{3}'`) accepts curl's `000`,
which curl prints when the connection is refused. The probe reports "ready"
before nginx listens, and the test races the server start. When that
happens, `smoke-server.sh` exits non-zero without saying which command
failed.

**(C) unauthenticated GitHub API, 12-11 (and likely contributing to A).**
Nine images resolve their upstream release through `api.github.com` at
build time (FG-050 latest-release; paperclip-full's `gh` + `gitleaks` from
FG-101/102). `ci-branch.yml` and `build.yml` pass `GITHUB_TOKEN` to their
build steps, but `ci-nightly.yml` did not, so the cold sweep ran
unauthenticated, at 60 requests/hour per shared runner IP. On 12-11,
`alertmanager-scratch-trixie` failed 2 minutes after FG-052 printed
`⚠ no GITHUB_TOKEN … API resolve may rate-limit`. This is also why PR CI and
the daily publish stay green on the same images. Every caller discards
`build-image.sh` stdout, so the actual HTTP error never reached the log.
This cause, like (A), is inferred from timing and missing plumbing, not
from a logged error.

The shepherd audit read this as "paperclip-slim, transient upstream flake".
It is neither.

## 9 canonical answers

See `_9-questions.md` for the question set.

1. **Who** — Forge maintainer; shepherd fleet-audit consumer of the nightly
   signal.
2. **When** — every 02:30 UTC `ci-nightly` run (and every manual dispatch).
3. **What success looks like** — `check-strict` gets through the whole
   sweep including `paperclip-full-trixie`. The job log shows root-disk
   headroom before the sweep, after the cleanup and after the sweep. Any
   future paperclip build failure prints the real error (last 40 log lines)
   in the job log.
4. **Urgency** — correctness. A nightly that is red 4 nights in 6 hides any
   real regression behind the known failure, and the fleet audit is already
   misreading it.
5. **Happy path** — runner boots → `Free runner disk` drops unused SDKs
   (Android, .NET, GHC, CodeQL, Swift, PowerShell, Chromium) and prunes the
   preloaded docker images, then logs `df -h` → tooling install → `make
   check-strict` → `Disk usage after check-strict` (always) logs `df -h` +
   `docker system df`.
6. **Edge cases / failure modes** —
   - actionlint is `go install`ed later in the job, so the Go toolcache
     (`/opt/hostedtoolcache/go`) must survive the cleanup. Only CodeQL goes.
   - A path missing from a future runner image: `rm -rf` on absent paths is
     a no-op, so the step does not go red.
   - A disk report is most needed when the sweep fails, so the report step
     is `if: always()`.
   - A server smoke whose ready probe accepts a non-answer passes when the
     server is fast and fails when it is slow. That is the 12-06 failure
     mode, so every `http_code` ready probe is checked against `000`.
   - Disk was not the cause after all: the log-tail change surfaces the real
     error, and the always() `df` shows the headroom, so the next failure is
     diagnosable either way.
   - Proving the fix before merge needs a dispatched run on the fix branch,
     but checkout was hard-coded to `ref: dev`. Schedule still pins `dev`;
     dispatch now tests `github.ref`.
7. **Out of scope** — splitting check-strict into parallel jobs, larger
   runners, a mid-sweep `docker builder prune`, shrinking paperclip-full.
   Revisit only if headroom after this change is still thin. Also out of
   scope: log-tail for non-paperclip builds (their outputs are small and
   haven't failed silently).
8. **How we know it's done** — see Gherkin below, plus a dispatched
   `ci-nightly` run on the branch that goes green with the headroom logged.
9. **Capabilities delivered or extended** —

   - NEW `ci.nightly-disk-headroom` — ci-nightly's check-strict frees the
     runner's root disk before the cold every-image sweep, logs headroom
     before and after (always), and on dispatch tests the dispatched ref.
   - NEW `ci.nightly-diagnosable-builds` — every acceptance test that builds
     a paperclip image captures the build log and prints its last 40 lines
     to stderr on failure; `scripts/build-image.sh` itself prints the last
     40 build-log lines to stderr on every failing exit (covers every
     caller); `smoke-server.sh` names the failing test command and its rc.
   - NEW `ci.nightly-github-api-auth` — ci-nightly's `make check-strict`
     step passes `GITHUB_TOKEN` like ci-branch/build, so build-time
     `api.github.com` release resolves are authenticated.
   - EXT `test.smoke-server-helper` — `--ready` probes based on `http_code`
     must reject curl's `000` (connection refused); nginx-scratch-alpine's
     probe now requires a real 1xx-5xx status, and the acceptance test
     enforces this for every such probe in the fleet.

## Gherkin acceptance

```
Scenario: disk freed before the sweep
  Given .github/workflows/ci-nightly.yml job check-strict
  When the steps are read in order
  Then a "Free runner disk" step precedes "make check-strict"
   And it removes /usr/local/lib/android, /usr/share/dotnet, /opt/ghc, /opt/hostedtoolcache/CodeQL
   And it does not remove /opt/hostedtoolcache wholesale or its go/ dir
   And it logs df -h

Scenario: disk usage reported even when the sweep fails
  Given job check-strict
  Then a "Disk usage after check-strict" step follows "make check-strict"
   And it has if: always()
   And it runs df -h

Scenario: a dispatched nightly tests the dispatched ref
  Given the actions/checkout step of check-strict
  Then its ref resolves to dev on schedule events
   And to github.ref otherwise

Scenario: paperclip build failures are diagnosable
  Given every tests/acceptance/*.sh that runs build-image.sh paperclip-*
  Then none of them redirect the build to /dev/null
   And each prints tail -n 40 of the build log to stderr on failure

Scenario: the log-tail pattern surfaces the root cause
  Given a build that prints 100 lines then "no space left on device" and exits 1
  When it is run through the log-tail pattern
  Then the failure propagates
   And stderr contains the root-cause line
   And stderr is bounded (does not contain the first line)

Scenario: nightly build-time GitHub API calls are authenticated
  Given the "make check-strict" step of ci-nightly check-strict
  Then its env sets GITHUB_TOKEN to ${{ secrets.GITHUB_TOKEN }}

Scenario: any failed build names its root cause
  Given scripts/build-image.sh called with stdout discarded
  When docker build fails
  Then the last 40 build-log lines are printed to stderr on every failing exit

Scenario: http_code ready probes cannot race the server
  Given every images/**/tests/*.sh whose --ready probe uses curl -w '%{http_code}'
  Then its grep pattern rejects "000"
   And accepts a real status such as "404"

Scenario: smoke-server names a failing test
  Given scripts/smoke-server.sh
  When the --test command exits non-zero
  Then "test failed (rc N): <command>" is printed to stderr

Scenario: the fix is proven on a real runner
  Given ci-nightly dispatched on the FG-103 branch
  Then check-strict completes green including paperclip-full-trixie
   And the job log shows df -h before and after the sweep
```

## References

- Plan: `docs/plan/FG-103-nightly-runner-disk-plan.md`
- Red test: `tests/acceptance/test_FG_103_nightly-runner-disk.sh`
- Failing runs: ci-nightly 47598828679 (12-06), 47736550710 (12-07),
  48214203506 (12-09, runner lost), 48458105323 (12-10); passing run
  47971893148 (12-08). 12-08/09/10 all ran at `e8257ad`.
- Capabilities: see `docs/specs/CAPABILITIES.md`
