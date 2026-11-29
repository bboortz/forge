# FG-094 — Plan: cosign identity switches from exact-main to regex

**Story**: [`docs/stories/FG-094-cosign-identity-regex.md`](../stories/FG-094-cosign-identity-regex.md)
**Status**: draft → ready → shipped
**Branch**: `feat/FG-094-cosign-identity-regex`

## Design delta

Documented cosign-verify command switches from
`--certificate-identity https://github.com/bboortz/forge/.github/workflows/build.yml@refs/heads/main`
to
`--certificate-identity-regexp '^https://github\.com/bboortz/forge/\.github/workflows/build\.yml@refs/heads/.*$'`.

The trust claim narrows from "signed on main" (which was never
enforced anyway — the daily cron only publishes from the default
branch, and the default is `dev` since SH-029) to the actual trust
boundary: "this specific workflow file in this specific repo,
signed under GitHub-Actions OIDC, on any branch the build has ever
run from." That is what the Fulcio subject already asserts. All
historical signatures satisfy the regex, so there is no re-sign
migration.

Two new gates close the "no CI caught this" root cause:

1. **`scripts/verify-no-stale-cosign-identity.sh`** — a grep gate in
   `make test-fast`. Fails the build if any tracked file (outside an
   allowlist: the gate script, this plan, and the story) contains the
   literal `build.yml@refs/heads/main`. Zero network cost. Catches
   doc drift at commit time.
2. **`verify-published` nightly matrix job in `.github/workflows/ci-nightly.yml`**.
   `scripts/discover-images.sh all` emits a JSON matrix; one job per
   image runs `cosign verify` with the documented regex against
   `ghcr.io/bboortz/<repo>:<primary-tag>`. If an image ever gets
   signed with an identity the documented regex can't match, a red
   cell shows up within 24h.

The 7 existing acceptance tests (`test_FG_001`, `test_FG_004`,
`test_FG_006`, `test_FG_007`, `test_FG_008`, `test_FG_009`, `test_FG_012`,
`test_FG_014`, `test_FG_015`) already have `cosign verify` calls under
`${PUBLISHED:-0}==1` guards. Those commands update identity to the
regex form but stay opt-in; the nightly matrix is the always-on gate.

## Alternatives rejected

- **Flip docs/tests to exact `@refs/heads/dev`** — would match today's
  reality and be simpler. Rejected because the next branching
  convergence (SH-NNN in some future quarter) would silently break
  verify again. Regex is one-time doc churn for an unlimited supply
  of future branch flips.
- **Tag-based identity (`refs/tags/v<N>`)** — forces retiring the
  daily cron or adding a tagging step to it. Too big for this fix;
  tracked as a possible future story.
- **Change `build.yml` to run on main** — scheduled workflows can
  only run against the default branch per GitHub's event spec.
  Workaround (external scheduler calling `gh workflow run build.yml
  --ref main`) adds infrastructure outside GitHub. Rejected.
- **Lift the opt-in cosign-verify tests to always-on** — adds ~60
  network calls per CI run (and would thrash Docker Hub / GHCR rate
  limits). Redundant with the nightly matrix, which already covers
  every image. The opt-in tests stay opt-in for maintainer-driven
  per-image verification.
- **Dual-document the old and new identity for 90 days** (per
  `memory/supply-chain.md`'s migration rule). Rejected: that rule
  applies when real signatures existed with the old identity. In
  this case the old identity was documentation only — no live image
  was ever signed with `@refs/heads/main`. A dual-document window
  would mislead, not help.

## Breaking changes

**Yes — the public verify command changes form.** Every consumer that
copy-pasted the old command will fail against newly-signed images once
their pin references the new identity.

Migration path for consumers:

```diff
- cosign verify \
-   --certificate-identity https://github.com/bboortz/forge/.github/workflows/build.yml@refs/heads/main \
-   --certificate-oidc-issuer https://token.actions.githubusercontent.com \
-   ghcr.io/bboortz/<image>:<tag>
+ cosign verify \
+   --certificate-identity-regexp '^https://github\.com/bboortz/forge/\.github/workflows/build\.yml@refs/heads/.*$' \
+   --certificate-oidc-issuer https://token.actions.githubusercontent.com \
+   ghcr.io/bboortz/<image>:<tag>
```

Consumer handoff doc shipped with this story (see `References` in the
story). Homelab repo's 8 Ansible pins flipped in a separate PR after
forge merges to dev.

## Merge plan

Blocking gates from `memory/workflow.md § Blocking gates`:

| Gate | Expected result |
|------|-----------------|
| hadolint / shellcheck / yamllint / actionlint | pass — no Dockerfile / workflow structural change, just one workflow matrix add |
| sid-pin audit | n/a (no pin changes) |
| verify-traceability | pass once CAPs registered + bidirectional links present |
| verify-no-stale-cosign-identity | **new** — passes on HEAD after sweep; sentinel test proves it fails on reintroduction |
| make test-acceptance | passes (FG-094 red test goes green after implementation) |
| build / scan / verify | n/a (no image touched) |
| image size | n/a |

None temporarily waived.

## Rollout plan

Standard: PR → dev merge → ci-release manual trigger → main → next
03:00 UTC cron re-signs every image. All historical signatures already
match the new regex, so there is no "wait for signatures to catch up"
window. `verify-published` matrix fires on the next ci-nightly (02:30
UTC) and reports green.

Consumer rollout (separate PRs):

1. Forge dev → main (user triggers ci-release).
2. Open homelab PR flipping 8 Ansible pins to the regex form.
3. Fleet guidance doc covers beaconry and any future consumers.

## Shipping evidence

Filled at pre-ship audit (step 6a).

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: documented verify command uses `--certificate-identity-regexp` | `tests/acceptance/test_FG_094_cosign-identity-regex.sh` § 1 | ✅ |
| Scenario: zero stale `@refs/heads/main` sites | `tests/acceptance/test_FG_094_cosign-identity-regex.sh` § 2 | ✅ |
| Scenario: gate fires on reintroduction | `tests/acceptance/test_FG_094_cosign-identity-regex.sh` § 3 | ✅ |
| Scenario: gate passes on clean HEAD | `tests/acceptance/test_FG_094_cosign-identity-regex.sh` § 4 | ✅ |
| Scenario: wired into test-fast | `tests/acceptance/test_FG_094_cosign-identity-regex.sh` § 5 | ✅ |
| Scenario: ci-nightly declares verify-published matrix | `tests/acceptance/test_FG_094_cosign-identity-regex.sh` § 6 | ✅ |
| Scenario: documented regex matches live subject (PUBLISHED=1) | `tests/acceptance/test_FG_094_cosign-identity-regex.sh` § 7 | ✅ |
| Scenario: CAPs registered + bidirectionally linked | `tests/acceptance/test_FG_094_cosign-identity-regex.sh` § 8 | ✅ |
| CAP `sign.cert-identity-regex` | `tests/acceptance/test_FG_094_cosign-identity-regex.sh` + `docs/specs/CAPABILITIES.md#signcert-identity-regex` | ✅ |
| CAP `arch.verify-no-stale-cosign-identity` | `tests/acceptance/test_FG_094_cosign-identity-regex.sh` + `docs/specs/CAPABILITIES.md#archverify-no-stale-cosign-identity` | ✅ |
| CAP `ci.verify-published-nightly` | `tests/acceptance/test_FG_094_cosign-identity-regex.sh` + `docs/specs/CAPABILITIES.md#civerify-published-nightly` | ✅ |
| EXT `verify.consumer-cmd` | `docs/specs/CAPABILITIES.md#verifyconsumer-cmd` (regex form noted) | ✅ |
| EXT `sign.cosign-keyless-oidc` | `docs/specs/CAPABILITIES.md#signcosign-keyless-oidc` (regex-friendly verifier noted) | ✅ |
