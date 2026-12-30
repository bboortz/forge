# FG-038 — Plan: split the nightly check-strict into two shards

**Issue**: #265 (extends FG-038, `ci.timeout-hardened`)
**Status**: ready
**Branch**: `fix/nightly-paperclip-job`

## Problem

`check-strict` runs every acceptance test and smoke in one job. Its wall time rose from ~50 min (early December) to
99-114 min on most nights, against a 120-min cap. It was cancelled on 2026-12-14.

Per-test times from the job logs:

| Night | Total | FG-098b (paperclip-slim) | FG-099c (paperclip-full) | Paperclip share |
|---|---|---|---|---|
| 12-25 | 69 min | 10.1 | 10.9 | 30 % |
| 12-26 | 112 min | 14.8 | 18.2 | 29 % |
| 12-28 | 106 min | 15.1 | 20.8 | 34 % |
| 12-29 | 105 min | 14.8 | 19.6 | 33 % |
| 12-30 | 98 min | 14.6 | 17.0 | 32 % |

The next slowest test is FG-035 (prometheus) at ~6 min. The rest of the variation is runner speed: on 12-25 every test was faster.

## Design delta

- `make check-strict SHARD=paperclip|rest` runs one half; without `SHARD` nothing changes for local runs.
- The paperclip half is derived, not listed: acceptance tests that call `build-image.sh paperclip-*`, plus the smokes of
  `images/paperclip-*`. A new test lands in exactly one half.
- `ci-nightly.yml` runs both as a matrix with `fail-fast: false`. The steps stay the same, so FG-103's checks still apply.
- FG-038 checks that both halves together equal the full set, without overlap.

## Alternatives rejected

- **Raise the cap**: hides the growth, and the issue rules it out.
- **One job per acceptance test, as in PR CI**: the nightly deliberately reuses images between tests on one runner; ~110 cold
  jobs would rebuild the same bases again and again.
- **Drop the paperclip builds from the nightly**: loses the cold-build check for the two heaviest images.

## Breaking changes

None for consumers. The nightly job name changes from `check-strict` to `check-strict (rest)` and `check-strict (paperclip)`.

## Merge plan

Full PR matrix (the Makefile change triggers it), plus a `ci-nightly` dispatch on this branch.

## Rollout plan

Active with the first 02:30 UTC nightly after the merge to `dev`. No release needed.

## Shipping evidence

| Item | Pointer | Status |
|------|---------|--------|
| Shards cover everything exactly once | `tests/acceptance/test_FG_038_ci-timeout-hardening.sh` section 4 | ✅ |
| CAP `ci.timeout-hardened` | same test + `docs/specs/CAPABILITIES.md` | ✅ |
| Both shards finish well below 120 min | [run 52850308873](https://github.com/bboortz/forge/actions/runs/52850308873): rest 73 min, paperclip 28 min | ✅ |
