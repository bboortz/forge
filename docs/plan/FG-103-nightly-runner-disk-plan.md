# FG-103 — Plan: ci-nightly runner disk + GitHub API auth + racing nginx-alpine probe + diagnosable failures

**Story**: [`docs/stories/FG-103-nightly-runner-disk.md`](../stories/FG-103-nightly-runner-disk.md)
**Status**: shipped
**Branch**: `feat/FG-103-nightly-runner-disk`

## Design delta

**Free runner disk before the sweep (`ci-nightly.yml`).** `check-strict` rebuilds every
image cold in one job on one `ubuntu-latest` runner. paperclip-full-trixie (~6.4 GB image,
plus its node + rust builder stages and BuildKit cache) is the last heavy build, and
that's where 12-07/09/10 died, the 12-09 one taking the runner down with it. A new
`Free runner disk` step (before tooling install) removes preinstalled SDKs the job never
touches: `/usr/local/lib/android`, `/usr/share/dotnet`, `/opt/ghc`, `/usr/local/.ghcup`,
`/opt/hostedtoolcache/CodeQL`, `/usr/share/swift`, `/usr/local/share/powershell` and
`/usr/local/share/chromium`. It also prunes the runner's preloaded docker images and logs
`df -h` before and after. `/opt/hostedtoolcache/go` stays because actionlint is
`go install`ed. A trailing `if: always()` step logs `df -h` + `docker system df`, so
headroom is visible on green and red runs alike.

**Dispatch tests the dispatched ref.** The checkout was hard-coded to `ref: dev`, so a
`workflow_dispatch` on a fix branch silently tested `dev`, and no CI fix could be proven
before merge. Now `ref: ${{ github.event_name == 'schedule' && 'dev' || github.ref }}`:
the schedule behaviour is unchanged, and dispatch tests what was dispatched.

**Authenticate build-time GitHub API calls.** The `make check-strict` step now sets
`GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}`, the same plumbing `ci-branch.yml` and
`build.yml` already have. `build-image.sh` forwards it as a build-arg to the 9
Dockerfiles that query `api.github.com`. Without it, the cold sweep's unauthenticated
calls share a 60/h per-IP budget on a shared runner (12-11: alertmanager failed right
after FG-052's no-token warning). The token is the job-scoped ephemeral
`secrets.GITHUB_TOKEN` with `contents: read`, as in ci-branch, and expires at job end.

**nginx-scratch-alpine ready probe.** `grep -qE '^[0-9]{3}'` on `curl -w '%{http_code}'`
accepts `000` (connection refused), so the probe passed before nginx listened and the
test raced the server (12-06: failed in 0.2 s, empty logs). It now requires
`^[1-5][0-9]{2}$`. It is the only `http_code` ready probe in the fleet, and the acceptance
test asserts that every such probe, current or future, rejects `000`.

**Diagnosability.** The six paperclip-building acceptance tests (098b, 099b, 099c, 100,
101, 102) capture `build-image.sh` output to a temp file and `tail -n 40` it to stderr on
failure (previously `>/dev/null`, so only "build failed" was printed).
`scripts/build-image.sh` itself now prints the last 40 build-log lines to stderr on
both failing exits (non-429 failure, and 429 retries exhausted), so every caller, not
just paperclip's tests, surfaces the root cause even with stdout discarded.
`scripts/smoke-server.sh` prints `test failed (rc N): <cmd>` instead of a bare non-zero
exit.

## Alternatives rejected

- **Call it a flake and re-run** (shepherd's suggestion). It was red 4 of 6 nights, with
  two independent, reproducible mechanisms. Re-running only hides them.
- **Larger runner / split check-strict into parallel jobs.** Costs money or restructures
  FG-017's single-job safety net. Revisit only if the post-fix `df` still shows thin
  headroom.
- **Mid-sweep `docker system prune` between acceptance tests.** Later tests reuse
  forge-local images built earlier (cold-build chaining), so pruning forces rebuilds and
  moves the risk into the timeout budget instead.
- **Third-party "free disk space" action.** It adds an unpinned supply-chain dependency
  for what is eight `rm -rf` lines.
- **Raise the nginx-alpine smoke's timeout.** The bug is that the probe never waits at
  all, so a longer timeout changes nothing.

## Breaking changes

None. No image, tag, verify command or attestation changes. The only behavioural CI
change is that `workflow_dispatch` of ci-nightly now tests the dispatched ref (it used to
always test `dev`); the scheduled run still pins `dev`.

## Merge plan

`make check` (lint + test-fast + acceptance, incl. new `test_FG_103`). PR CI full tier.
**Plus a `ci-nightly` dispatch on this branch going green**, the only real proof that the
disk fix holds for the full cold sweep.

## Rollout plan

Merge to `dev`. The next 02:30 UTC scheduled ci-nightly runs on `dev` with the fix.
No `main` promotion is needed for the nightly, which runs from `dev`.

## Shipping evidence

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: disk freed before the sweep | `tests/acceptance/test_FG_103_nightly-runner-disk.sh` §1 | ✅ |
| Scenario: disk usage reported even when the sweep fails | `test_FG_103` §2 | ✅ |
| Scenario: a dispatched nightly tests the dispatched ref | `test_FG_103` §3 | ✅ |
| Scenario: paperclip build failures are diagnosable | `test_FG_103` §4 | ✅ |
| Scenario: the log-tail pattern surfaces the root cause | `test_FG_103` §5 (behavioural) | ✅ |
| Scenario: nightly build-time GitHub API calls are authenticated | `test_FG_103` §8 | ✅ |
| Scenario: any failed build names its root cause | `test_FG_103` §9 + local failing-build probe (below) | ✅ |
| Scenario: http_code ready probes cannot race the server | `test_FG_103` §6 + local repro (below) | ✅ |
| Scenario: smoke-server names a failing test | `test_FG_103` §7 | ✅ |
| Scenario: the fix is proven on a real runner | ci-nightly dispatch [48893728466](https://github.com/bboortz/forge/actions/runs/48893728466) at `a7fcf43`: `check-strict` ✔ (1 h 54 m), all 51 verify-published ✔ | ✅ |
| CAP `ci.nightly-disk-headroom` | `test_FG_103` §1-3 + `docs/specs/CAPABILITIES.md#ci.nightly-disk-headroom` | ✅ |
| CAP `ci.nightly-diagnosable-builds` | `test_FG_103` §4,5,7 + `CAPABILITIES.md#ci.nightly-diagnosable-builds` | ✅ |
| CAP `ci.nightly-github-api-auth` | `test_FG_103` §8 + `CAPABILITIES.md#ci.nightly-github-api-auth` | ✅ |
| CAP `test.smoke-server-helper` (EXT) | `test_FG_103` §6 + `CAPABILITIES.md#test.smoke-server-helper` | ✅ |
| Self-consistency: no regressions in sibling workflow tests | FG-021, FG-038 acceptance green | ✅ |

### Evidence notes

- **Real runner (dispatch 48893728466, 2026-12-11)**: `Free runner disk` took `/` from 58G used / 87G free to 27G used / 118G free (+31G). The cold sweep peaked at 104G used / **42G free** (`docker system df`: images 65GB, build cache 28GB, volumes 12GB). Without the free step, the same sweep would have left about 10G on this 145G runner. On runner images with a smaller root it runs out, which matches the 12-07/09/10 paperclip-full deaths. There was no `no GITHUB_TOKEN` warning. FG-098b/099b/099c/100/101/102 (paperclip) and nginx-scratch-alpine smokes all passed.
- **PR CI**: #262 ci-branch run 48893737137: 105 pass / 9 skipped / 0 fail.
- **Probe race (local)**: run through `smoke-server.sh` with a CPU-throttled container (`--cpus=0.01`), the old `^[0-9]{3}` probe failed 10/10 with empty container logs (the 12-06 signature), and the new `^[1-5][0-9]{2}$` probe failed 0/10. Unthrottled, both passed 25/25. Against a closed port, the old probe reports READY on `000` and the new one does not.
- **Failing-build probe (local)**: a throwaway image with a failing `RUN`, with stdout discarded, still showed the root-cause line in the 40-line stderr tail from `build-image.sh`.
- **Mutation check**: 11/11 mutations of the fix were killed by `test_FG_103`.
- **Gates**: `make lint`, `make test-fast`, `verify-traceability`, FG-021/038/080/097/103 acceptance all passed locally.
