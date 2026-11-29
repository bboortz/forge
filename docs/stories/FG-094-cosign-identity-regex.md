---
id: FG-094
slug: cosign-identity-regex
status: in-progress
owner: @benni
created: 2026-11-29
---

# FG-094 — Cosign identity switches from exact-main to regex

Forge's documented `cosign verify` command pins
`--certificate-identity …/build.yml@refs/heads/main`. Live images have
been signed `@refs/heads/dev` since SH-029 flipped the default branch to
`dev` (scheduled workflows run against the default branch; `GITHUB_REF`
becomes `refs/heads/dev`). No gate in forge caught this — every
acceptance-test `cosign verify` sits behind a `PUBLISHED=1` opt-in
guard and never runs in `make check`. The result: forge's core
supply-chain promise ("downstream consumers can verify a Forge digest")
is silently broken against every published image today (first observed
externally by homelab's HL-006 Nextcloud 35 upgrade pre-flight 2026-11-29).

FG-094 switches the documented identity from a branch-pinned exact
match to a branch-agnostic regex (`--certificate-identity-regexp
'^https://github\.com/bboortz/forge/\.github/workflows/build\.yml@refs/heads/.*$'`).
Robust to any future default-branch flip; the trust boundary is the
workflow file in this repo under GHA OIDC, not a specific branch.
Adds a commit-time grep gate (`verify-no-stale-cosign-identity`) so
new `@refs/heads/main` strings can't re-enter the tree, and a nightly
`verify-published` matrix job that runs `cosign verify` with the
documented regex against every live `ghcr.io/bboortz/*:latest` so
real-world regressions surface within 24h.

## 9 canonical answers

1. **Who** — every downstream consumer that runs `cosign verify` against
   a forge-signed digest (homelab Ansible deploys, beaconry hub/scout,
   future auditors running the BSI compliance report). Also every
   maintainer editing docs or stories who would otherwise paste the
   stale `@refs/heads/main` form.
2. **When** — fires on three triggers: (a) consumer verifies a forge
   image (the always-broken-today path); (b) maintainer edits docs or
   tests and introduces a stale identity string (commit-time gate);
   (c) scheduled cron publishes against a non-default branch for any
   reason (nightly `verify-published` catches it next day).
3. **What success looks like** — `cosign verify` with the documented
   regex exits 0 against every published forge image on an unchanged
   workstation. `grep -r 'build\.yml@refs/heads/main' .` in the forge
   tree returns zero hits (one allowlisted site: the grep gate itself).
   `make test-fast` runs `verify-no-stale-cosign-identity` and exits 0
   on current HEAD. ci-nightly `verify-published` matrix cell green for
   every image.
4. **Urgency** — correctness (forge's core sign/verify promise is
   broken today) + foundation (this gap also means no gate would catch
   a future silent drift). Not security-critical in the "RCE" sense —
   the trust claim is intact, the documented command to exercise it
   just doesn't work.
5. **Happy path** —
   1. PR lands: docs, specs, stories, tests, plan, README move from
      `@refs/heads/main` → regex form; `scripts/verify-no-stale-cosign-identity.sh`
      wired into `make test-fast`; `scripts/verify-published.sh` and
      `ci-nightly.yml` matrix cell added.
   2. User merges PR to dev → `make check` green on dev.
   3. User triggers `ci-release` → dev → main fast-forwards.
   4. Consumer (homelab PR; separate handoff) flips the 8
      `@refs/heads/main` pins to the regex form; `make deploy-nextcloud-upgrade`
      pre-flight passes.
   5. Next 02:30 UTC `ci-nightly` fires `verify-published` against every
      live forge image; every cell green. Any future identity drift
      lights up a red cell within 24h.
6. **Edge cases / failure modes** —
   - A forge image signed via `workflow_dispatch` on a feature branch
     would have `@refs/heads/<branch>` as subject; the documented regex
     still matches. Trust claim weakens to "signed by *some* branch of
     the workflow in this repo under GHA OIDC" — acceptable because
     the branch suffix never was an attestation (any attacker with
     dev-write could sign the same way). If stricter trust is ever
     needed, it's a subsequent CAP, not this one.
   - Nightly `verify-published` depends on GHCR anonymous pulls +
     Fulcio/Rekor reachability. Network flakes → one red cell; not
     wired into main-branch gates, won't block release.
   - The grep gate false-positives on legitimate historical references
     ("the pre-FG-094 identity was `@refs/heads/main`"). Allowlist by
     filename regex: the gate script itself, `CHANGELOG.md` (if it ever
     lands), and this story + plan.
7. **Out of scope** — (a) changing how forge signs (keyless OIDC cert
   contents are what GitHub + Fulcio produce, not something forge
   controls); (b) migrating cosign to v3 (tracked in IDEAS.md);
   (c) flipping consumer-side pins (homelab + beaconry handled by a
   separate handoff PR per the user); (d) retiring the `PUBLISHED=1`
   opt-in cosign-verify in the 7 acceptance tests (updated to regex
   form but kept opt-in — nightly `verify-published` is the
   always-on gate); (e) tag-based identity (`refs/tags/v<N>`) — would
   require retiring the cron publish, deferred.
8. **How we know it's done** — see Gherkin below.
9. **Capabilities delivered or extended** —
   - NEW `sign.cert-identity-regex` — documented `cosign verify`
     command uses `--certificate-identity-regexp` matching any branch
     of the forge build workflow under GHA OIDC.
   - NEW `arch.verify-no-stale-cosign-identity` — commit-time grep
     gate in `make test-fast` rejects the string
     `build.yml@refs/heads/main` outside an allowlisted set of
     historical-context files.
   - NEW `ci.verify-published-nightly` — `ci-nightly.yml` matrix job
     runs `cosign verify` with the documented regex against every
     published `ghcr.io/bboortz/<image>:<primary-tag>` nightly.
   - EXT `verify.consumer-cmd` — rewrites to the regex form; the
     "stable public interface" promise now covers any future default-
     branch flip.
   - EXT `sign.cosign-keyless-oidc` — no signing change; entry notes
     the regex-friendly verifier now in effect.

## Gherkin acceptance

```gherkin
Scenario: documented verify command uses --certificate-identity-regexp
  Given the forge repo at HEAD
  When  README.md is read
  Then  it contains "--certificate-identity-regexp"
  And   it does NOT contain "build.yml@refs/heads/main"

Scenario: zero stale @refs/heads/main sites in documented contexts
  Given the forge repo at HEAD
  When  grep -r 'build\.yml@refs/heads/main' is run across tracked files
  Then  only an allowlisted set of files matches (the grep gate itself,
        this story, and this plan)

Scenario: verify-no-stale-cosign-identity gate fires on reintroduction
  Given the forge repo at HEAD
  When  a sentinel string "build.yml@refs/heads/main" is seeded into
        README.md
  And   scripts/verify-no-stale-cosign-identity.sh is run
  Then  exit code is non-zero
  And   the sentinel path is named in stderr

Scenario: verify-no-stale-cosign-identity gate passes on clean HEAD
  Given the forge repo at HEAD with no sentinel
  When  scripts/verify-no-stale-cosign-identity.sh is run
  Then  exit code is 0

Scenario: verify-no-stale-cosign-identity is wired into test-fast
  Given the forge repo at HEAD
  When  `make -n test-fast` is parsed
  Then  the output references scripts/verify-no-stale-cosign-identity.sh

Scenario: ci-nightly runs a verify-published matrix cell per image
  Given the forge repo at HEAD
  When  .github/workflows/ci-nightly.yml is read
  Then  it declares a verify-published job
  And   the job uses discover-images.sh "all" to emit the matrix
  And   the job's cosign verify step uses --certificate-identity-regexp

Scenario: documented regex matches the live subject on a known digest
  Given cosign is installed and GHCR is reachable (PUBLISHED=1 only)
  When  cosign verify --certificate-identity-regexp <documented regex>
        is run against ghcr.io/bboortz/python-slim-trixie:latest
  Then  exit code is 0

Scenario: CAPs registered + bidirectionally linked
  Given the forge repo at HEAD
  Then  docs/specs/CAPABILITIES.md contains "### sign.cert-identity-regex"
  And   docs/specs/CAPABILITIES.md contains "### arch.verify-no-stale-cosign-identity"
  And   docs/specs/CAPABILITIES.md contains "### ci.verify-published-nightly"
  And   each entry points back to tests/acceptance/test_FG_094_cosign-identity-regex.sh
  And   `make verify-traceability` exits 0
```

## References

- Plan: [`docs/plan/FG-094-cosign-identity-regex-plan.md`](../plan/FG-094-cosign-identity-regex-plan.md)
- Red test: [`tests/acceptance/test_FG_094_cosign-identity-regex.sh`](../../tests/acceptance/test_FG_094_cosign-identity-regex.sh)
- Context: homelab HL-006 handoff `/home/benni/.claude/jobs/e907b4a7/tmp/forge-cosign-identity-handoff.md`
- Upstream constraint: [GitHub Actions `schedule` event uses the default branch's `GITHUB_REF`](https://docs.github.com/en/actions/writing-workflows/choosing-when-your-workflow-runs/events-that-trigger-workflows#schedule)
- Supersedes documented identity in: `memory/supply-chain.md`, `memory/design-decisions.md § Attestation triple`
- Capabilities: see [`docs/specs/CAPABILITIES.md`](../specs/CAPABILITIES.md)
