# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Forge follows the fleet's **unreleased-batching** convention (shared with
shepherd/homelab/kernel-test): every PR adds its notes under
`## [Unreleased]` and leaves `./VERSION` alone. To cut a release,
`make release-prep BUMP=patch|minor|major` (FG-105) derives the next version
from the latest `v*` tag, stamps the `[Unreleased]` body as
`## [vX.Y.Z] - YYYY-MM-DD`, and writes `./VERSION`. That diff goes to `dev` as a
`chore/release-prep-X.Y.Z` PR. `ci-release.yml` then refuses to promote
`dev` → `main` and tag `v$(cat VERSION)` unless that heading exists and
`[Unreleased]` is empty again. Sections v0.1.20–v0.1.31 were backfilled from
git history (each entry under the first tag that contained it).

This file is seeded from `docs/stories/FG-*.md` — every FG story with
`status: shipped` as of 2026-12-01, grouped by theme rather than
chronologically, to give newcomers a readable history without replaying 97
individual story diffs. See `docs/stories/INDEX.md` for the authoritative,
one-line-per-story status board.

## [Unreleased]

## [v0.2.4] - 2027-01-02

### Changed

- **hermes-app-trixie: `nousresearch/hermes-agent` v1.1.2 → v1.1.3** (tag `:1.1.2` → `:1.1.3`). Routine, no security
  reason; upstream rolls up 1,691 PRs, full notes come with v1.2.0. **Speech-to-text now runs locally by default** and
  downloads a model of about 35 MB, also where Hermes itself had chosen the Nous subscription; an engine you picked stays.
  The image gains poppler, a CJK font and the speech engine. Scanners now report CVE-2026-52490 (critical) for its
  `libtiff6`; the bug is in the `tiffcrop` tool, which the image does not contain. Back up `~/.hermes` before recreating the container, as usual.
- **github-runner-noble: pip `fastapi` 0.170.8 → 0.170.9** (`requirements-dev.txt`). Routine: dependency caches no longer
  keep overrides and apps alive.

### Fixed

- **README names the Python images that are still built.** `python-slim-trixie` and `python-scratch-trixie` moved under
  `base/` and were last built on 2026-11-20, but the README still offered them as rebuilt daily. Its example Dockerfiles and
  `pip` command also failed on the current images, which start `python3` themselves and run as uid 65532. FG-004 now fails
  if the README names an image that is not published.
- **The daily publish builds `main` again, not `dev`.** GitHub runs a schedule only on the default branch, so since that
  became `dev`, unreleased changes reached consumers the same night. `publish-cron.yml` now starts `build.yml` on `main`.
  Security fixes need a release or a manual publish from now on. New signatures carry `@refs/heads/main`; the documented
  verify command accepts both.

## [v0.2.3] - 2026-12-31

### Changed

- **github-runner-noble: hadolint v2.19.0 → v2.20.0.** Routine weekly-audit bump, no security reason. CI jobs on this
  runner may see new warnings: hadolint now fills in `ARG` and `ENV` values before it checks, so `ARG TAG=latest` with
  `FROM debian:$TAG` gives DL3007. A broken hadolint config file is now an error, also with `--no-fail`.
- **Forge's CI lints with hadolint 2.20.0, and DL3007 is switched off** (`.hadolint.yaml`). All 55 new findings were
  Forge's own images, which follow `:latest` on purpose. `verify-dockerfile-conformance` still rejects an unlisted
  third-party image.
- **github-runner-noble: pip `fastapi` 0.168.5 → 0.170.8** (`requirements-dev.txt`). Routine, no security reason. `GET`
  routes now also answer `HEAD`, so a test that expects `405` for `HEAD` needs a change. 0.169.0 adds MCP support
  (`app.mcp()`); the rest are fixes. Dependency constraints are unchanged.

### Fixed

- **A build no longer fails because its cache cannot be saved.** On 2026-12-31 GHCR answered "blob unknown" while
  the build cache was uploaded; six finished images were not published for that reason alone.
- **FG-111 no longer fails at random in CI.** The test stopped the database to read the server
  version. If the server was still starting, it crashed. The test now asks a running server in mode
  `local_trusted`.
- **CI lints with a pinned hadolint (now 2.20.0, see above).** It always installed the newest release, and 2.20.0 reports 55 new
  DL3007 warnings, so the nightly stopped at lint before any test ran. FG-104 keeps CI and the runner image on
  the same version.
- `scripts/secret-scan.sh` no longer prints `tr: write error: Broken pipe` in CI and some hooks. The scan results were
  right. Shepherd is repinned to `v0.13.6-rc18`.
- **paperclip-slim/full-trixie: no build tools, and the real version (FG-111).** The prune step kept
  storybook, turbo, playwright and an old vite on disk, and the image called itself 0.3.1, so
  scanners reported CVEs that do not apply. 7 of 17 critical findings are gone from the full image,
  which shrinks from 7.17 to 6.85 GB. The build now stops if build tools are left.
- **Nightly `check-strict` no longer runs at the edge of its 120-minute cap.** It took 99 to 114 minutes on most nights and was cancelled on 2026-12-14. The paperclip images, a third of that time, now run in a parallel job (`make check-strict SHARD=paperclip`, the other half is `SHARD=rest`). Without `SHARD`, `make check-strict` still runs everything. (#265)

## [v0.2.2] - 2026-12-30

### Security

- **ergo-scratch-trixie: Ergo v2.19.2 → v2.19.3.** Fixes GHSA-gj74-f57v-5w48 (critical): with the PostgreSQL history backend enabled, anyone who can join the server could read and insert messages in any channel or direct conversation. v2.18.0 to v2.19.2 are affected; the in-memory, MySQL and SQLite backends are not. No config or database format changes, and the image tag stays `:2.19`. The upgrade does not remove messages an attacker already inserted.
- Secret gate from shepherd SH-075 (`scripts/secret-scan.sh`). The old pre-push hook ran `gitleaks --staged`, and nothing is
  staged at push time, so a committed secret passed. Now every pushed commit and every commit of a PR is scanned, and the
  nightly scans the full history. `make tools` reports a missing `gitleaks`, which the hooks need. Shepherd is repinned to `v0.13.6-rc17`, whose fix agent may not edit the gate's files.
- **uptime-kuma-slim-trixie: mongodb driver 4.17.2 → 7.10.1.** Fixes CVE-2026-126837 (GHSA-qmhq-mh7j-xr7c, critical): SRV validation could send database traffic to a host outside the expected domain. Upstream still pins `~4.17.2` on every release and on master, so the build replaces it until upstream catches up. Only MongoDB monitors use the driver. If you have one: driver 7.x needs MongoDB server 4.2 or newer, no longer supports `MONGODB-CR` logins, and `MONGODB-AWS` logins need `@aws-sdk/credential-providers`, which the image does not ship. (#267)
- **ergo-scratch-trixie: Ergo v2.19.1 → v2.19.2** (tag stays `:2.19`). Upstream security release fixing four denial-of-service advisories: [GHSA-jv5f-9pg4-2wrv](https://github.com/ergochat/ergo/security/advisories/GHSA-jv5f-9pg4-2wrv) (High, multiline batches bypass fakelag), [GHSA-mwxq-2j23-9h35](https://github.com/ergochat/ergo/security/advisories/GHSA-mwxq-2j23-9h35) (High, metadata crash), [GHSA-j4wf-v9vg-932p](https://github.com/ergochat/ergo/security/advisories/GHSA-j4wf-v9vg-932p) (High, SQLite history backend) and [GHSA-x98v-99j6-r6pm](https://github.com/ergochat/ergo/security/advisories/GHSA-x98v-99j6-r6pm) (Medium, soft-banned IP connections). Upstream says there are no config or database format changes, so no state migration is needed.
- **`make check-versions` now matches repo-level GitHub advisories.** Ergo's advisories have no package name and use a hyphen range (`v2.0.0-v2.19.1`); the checker skipped both, so the release above showed up as `behind` instead of `vulnerable`. FG-104's acceptance test covers both forms.

### Changed

- **github-runner-noble: hadolint v2.17.0 → v2.19.0.** Routine weekly-audit bump, no security reason. CI jobs on this runner may see new warnings on existing Dockerfiles: v2.18.0 catches cases some rules missed before (DL3008/DL3013/DL3018/DL3041 packages after a flag with an attached value, DL3028 gems after valueless options, ShellCheck on `RUN` after non-identifier `ENV`/`ARG` names), and v2.19.0 reports every ShellCheck finding of a `RUN` instead of only the first and checks `dnf5` commands.
- **github-runner-noble: pip `fastapi` 0.168.3 → 0.168.5** (`requirements-dev.txt`). Routine weekly-audit bump: route-cache fixes and faster routing for apps with many routes. Dependency constraints are unchanged.
- **hermes-app-trixie: `nousresearch/hermes-agent` v1.0.8 → v1.1.2** (tag `:1.0.8` → `:1.1.2`). Also fixes [GHSA-2x44-5wj9-476c](https://github.com/NousResearch/hermes-agent/security/advisories/GHSA-2x44-5wj9-476c) (High, published after the bump): `hermes sessions recover --allow-partial` on a crafted database file could run arbitrary commands. The pip package stays `hermes-agent 1.0.6`. v1.1.0 is upstream's curated release over v1.0.1–v1.0.8 (video generation, the `hermes_sdk` plugin SDK beta, multi-step computer use). v1.1.1 fixes mobile sign-in against v1.1.0 gateways, and v1.1.2 rolls up 343 PRs. Things operators may notice: NeMo Relay plugins and Guardrails/response-cache settings need migrating to Relay 1.x (`hermes doctor` reports them), retired xAI main models need `hermes migrate xai --apply`, and `hermes gateway migrate` drops `--address`/`--keep-webapp-address`. Back up `~/.hermes` before recreating the container, as usual.

### Fixed

- **`make check-versions` no longer reports hermes-agent v1.1.2 as vulnerable to GHSA-2x44-5wj9-476c.** The advisory's range (`<= 1.0.8`) counts release tags, while the audit compares the pip version, which is still 1.0.6 at v1.1.2. The fix has shipped since v1.1.0, so the advisory is recorded as accepted with that reason.
- **`make test-images` / `make check` now run the smoke tests of nested images.** `scripts/test-images.sh` only looked one level under `images/`, so the 26 images in `base/`, `builder/`, `pre-builder/` and `mirror/` were skipped in the full run: 177 of 320 smoke scripts ran, and nightly `check-strict` still reported `0 failure(s)`. It now finds image dirs the same way `discover-images.sh` does, and prints the path relative to `images/`, so `base/python-slim-trixie` and `pre-builder/python-slim-trixie` can be told apart. A run that finds no smoke scripts now fails, and FG-002 checks in PR CI that every smoke script on disk is discovered (`test-images.sh --list`).

## [v0.2.1] - 2026-12-25

### Security

- repin shepherd reusable workflows to v0.13.6-rc14 (af454e3).
  The auto-merge gates now judge an agent PR from trusted data: only version changes of npm packages
  already in use can merge on their own, everything else needs a human (bboortz/shepherd#99).

## [v0.2.0] - 2026-12-25

### Added

- **FG-110 — new image `ergo-scratch-trixie:2.19`**: the Ergo IRC server v2.19.1, built from source onto a scratch runtime (uid 65532, no shell, ~35 MB). Paths match `ghcr.io/ergochat/ergo`, so existing configs and data keep working. Differences from upstream's image: `/ircd/ircd.yaml` must be supplied, and health checks use `/hc tcp://127.0.0.1:6667` instead of `nc`. The version is pinned and tracked by `make check-versions`. Known at release: two High findings in upstream's vendored `golang.org/x/text` (GO-2026-5970, GO-2026-6629), no Critical in the binary.
- **FG-107 — cosign v3 migration story and plan (no pipeline change yet)**: the move from cosign v2.6.6 to the v3 line is staged in three phases so no consumer breaks: (1) v3 binary everywhere with the legacy `.sig`/`.att` format, and `make sign-local` rewritten around a tlog-less signing config, because v3 rejects `--tlog-upload=false`; (2) every digest signed in both legacy and Sigstore-bundle format, with the README stating the verifier floor; (3) bundle-only at least 90 days later. A local spike measured the floor: cosign v2.4.3 can't see bundle-format signatures, v2.6.5+ and v3 verify both. `memory/supply-chain.md` is corrected accordingly, and the stale v3 entry in `IDEAS.md` now points at FG-107.
- **FG-108 — gate against piping remote scripts to a shell**: `make verify-no-pipe-to-shell` (part of `test-fast`) fails with `file:line` when a script, workflow, Dockerfile or Makefile feeds a downloaded script straight to a shell, including pipes split over lines and the `sh -c`, `eval` and process-substitution forms.
- **FG-109 — gate on Claude's launch context**: `make verify-claude-context` (part of `test-fast`) fails when `CLAUDE.md` plus its imports exceed 24,000 bytes, or when a `memory/` file or `.claude/rules/` pointer goes dead.

### Changed

- **`make tools` installs syft, grype and cosign from the images CI uses** (FG-108), through `scripts/install-tool-from-docker.sh`. It previously piped Anchore's unpinned `main/install.sh` to `sh` and downloaded cosign without a checksum. It now needs docker. FG-041's cosign pin check follows the Makefile's new image reference.
- **Claude Code reads most `memory/` files on demand** (FG-109): `CLAUDE.md` imports only `code-quality.md` and `workflow.md`; the rest are reached through a table and path-scoped `.claude/rules/`. Project context at launch drops from about 80 KB to 20 KB.
- **Shepherd reusable workflows repinned to v0.13.6-rc13** (0c524c4), via rc11 and rc12. Since rc12 the pin also selects shepherd's scripts. rc13 closes ways for a crafted fix diff to run code after the sandbox or get past the file and size limits (bboortz/shepherd#96).

### Removed

- `scripts/install-anchore-tool.sh` (FG-108): a retry wrapper around Anchore's `curl | sh` installer that nothing has called since syft/grype moved to Docker Hub pulls on 2026-11-08 (02a1465).

### Fixed

- **CI no longer needs a Docker Hub login to start BuildKit**: every `setup-buildx-action` step pulls BuildKit from `mirror.gcr.io`. On 2026-12-24 `auth.docker.io` refused tokens with 403 and failed FG-063 on `dev` and FG-035 on PR #303 before their tests started. FG-021's test checks that every buildx step uses the mirror.

### Security

- `shepherd-gates.yml` `resolve-pr`: PR label names and event fields now reach the
  script through `env:` instead of `${{ }}` pasted into `run:`, so a label name
  containing a quote can no longer inject shell into a job that holds the workflow
  token. The label check is now an exact match (a `not-shepherd-agent` label no
  longer counts), and the job runs with `pull-requests: read` only. Synced from
  bboortz/shepherd#98.

## [v0.1.35] - 2026-12-21

### Added

- **FG-106 — Windows-only npm CVE triage committed and checked**: `memory/supply-chain.md` now documents the cross-spawn 7.0.6 CVEs (CVE-2026-137199 / GHSA-ghv9-86vm-4v8m Critical + two Highs) as Windows-only false positives accepted via `scan.nonzero-accepted`, GHSA-keyed, with no waiver or override. The affected list is corrected: uptime-kuma-slim-trixie ships cross-spawn at runtime, so it is affected alongside paperclip slim + full. New `test_FG_106` fails if the note's affected list drifts from the scan baselines, if a baseline uses the CVE alias, or if the acceptance moves into a PROMISES waiver.

### Fixed

- **FG-013 no longer races upstream merges**: the test compared the built beaconry-scout's resolved `latest` sha with upstream HEAD read *after* a ~65 s build, so a beaconry merge mid-build failed dev ci-branch 50781780525 (resolved `046f51e`, HEAD moved to `f37ade6` 63 s later). HEAD is now sampled before and after the build and the revision must match one of them; a stale/cached resolution still fails both.

## [v0.1.34] - 2026-12-21

### Fixed

- **CI apt installs survive a broken runner-image apt repo**: GitHub's ubuntu runner preconfigures `packages.microsoft.com`, which answered `403 Forbidden` for 26.04 `resolute` on 2026-12-21 and failed `apt-get update` (exit 100) before any Forge code ran (dev ci-branch 50738963075 FG-046b; PR #295 FG-010 + FG-048b). New `scripts/ci-apt-install.sh` drops the Microsoft source (CI installs only Ubuntu-archive `jq`/`python3-yaml`) and retries `apt-get update` 3× with backoff; all five apt steps in `ci-branch.yml` + `ci-nightly.yml` use it.

### Changed

- **hermes-app-trixie: `nousresearch/hermes-agent` v1.0.7 → v1.0.8** (tag `:1.0.7` → `:1.0.8`). Routine weekly-audit patch bump, no security reason: the pip package stays `hermes-agent 1.0.6`, outside every published GHSA range. Upstream rolls up 416 PRs (CLI streaming, session search, scheduled-job staggering, webhook queueing); no state migration noted. Back up `~/.hermes` before recreating the container as usual.

## [v0.1.33] - 2026-12-19

### Fixed

- **Docs-only PRs no longer get a red ci-branch run**: when the affected-only discover step finds no tests (e.g. a release-prep PR touching only `CHANGELOG.md` + `VERSION`), `acceptance-matrix` is now skipped. Before, GitHub failed the whole run evaluating an empty matrix ("matrix must define at least one vector", run 50502839183), even though the required aggregate check passed. `dependabot-automerge` also skips release PRs into `main`, which it previously left as expired approval-wait runs, like shepherd-gates did (run 50505702674).
- **Release PRs no longer show a red shepherd-gates run**: `ci-release` opens the dev → main PR as `github-actions[bot]`. Runs that bot triggers need manual approval, so shepherd-gates expired as a failure on every release PR since at least 2026-12-05 (e.g. run 50505703083 on v0.1.32's #289). Its `pull_request` trigger now ignores PRs into `main`; release PRs never carry the `shepherd-agent` label, so no gate is skipped. Also corrected `ci-release.yml`'s note on `main`'s classic protection, which no longer requires `resolve-pr`.

## [v0.1.32] - 2026-12-19

### Added

- **FG-105 — release notes are stamped per version**: `make release-prep BUMP=patch|minor|major` bumps `VERSION` from the latest `v*` tag and moves `[Unreleased]` under `## [vX.Y.Z] - <date>` (`scripts/changelog-stamp.py`). `ci-release` preflight now refuses to tag unless that heading exists and `[Unreleased]` is empty. v0.1.20–v0.1.31, which all shipped with their notes left in `[Unreleased]`, are backfilled into their own sections.

### Fixed

- **CI ShellCheck install no longer depends on Docker Hub**: every CI job pulled `koalaman/shellcheck:v0.12.0` from Docker Hub (#281), and anonymous pulls from shared runner IPs hit `429 Too Many Requests` (ci-branch 50494809179). New `scripts/install-shellcheck.sh` installs the upstream GitHub release tarball verified against a pinned SHA256, with Docker Hub as the fallback. `install-tool-from-docker.sh` now backs off 15/30/45 s over 4 attempts (was 5/10 s over 3). `make check-versions` tracks the ShellCheck pin.
- **Registry 5xx no longer fails a build outright**: `scripts/build-image.sh`'s SH-019 retry (previously HTTP 429 only) also retries a registry's own 502/503/504 on a manifest/blob request, matched on the registry-response line so other failures still fail fast. ci-branch 50484231977 (FG-095) died on one Docker Hub `502 Bad Gateway`.

## [v0.1.31] - 2026-12-19

### Security

- **paperclip-slim-trixie + paperclip-full-trixie: prod prune never ran** — `pnpm install --prod` must purge + relink `node_modules`; without a TTY pnpm asked for confirmation, got none and exited 0 without pruning, so published images shipped every devDependency (storybook, vite, turbo, vitest, typescript, …). `CI=true` skips the prompt and a build guard fails if `.modules.yaml` still includes devDependencies. The embedded SBOM now catalogs **installed** packages (`--select-catalogers +javascript-package-cataloger`, lockfiles excluded) instead of lockfile declarations. Baselines regenerated from the first honest scan (13 CRITICALs, all triaged): 4 paperclip-server GHSAs are false positives (fixed upstream in 2026.410/416; grype matches the workspace's stale `package.json` version 0.3.1, image runs v2026.1214.0); cross-spawn GHSA-ghv9 and GO-2026-6604 Windows-only; proxy-addr GHSA-jqcg (prod, via express) fixed on upstream master, arrives with the next paperclip release; storybook / vite and the esbuild / typescript Go binaries (GO-2024-2887, GO-2025-3563, GO-2026-4337, GO-2026-6612) stay installed through optional peer dependencies (better-auth, lexical) and are never run by the server. FG-098b / 099b / 099c: both images serve `:3100` against postgres-slim-trixie.
- **hermes-app-trixie: `nousresearch/hermes-agent` v2026.8.13 → v1.0.7** (tag `:2026.8.13` → `:1.0.7`). The old pin was hermes-agent 0.20.1, exposed to [GHSA-8hwc-9vw4-p6q9](https://github.com/NousResearch/hermes-agent/security/advisories/GHSA-8hwc-9vw4-p6q9) (HIGH: any allowed chat user could run host shell commands through the messaging gateway, the mode this image runs in), [GHSA-jhq9-2fj9-wjvq](https://github.com/NousResearch/hermes-agent/security/advisories/GHSA-jhq9-2fj9-wjvq) (HIGH: dashboard git routes allow arbitrary file overwrite) and GHSA-rfch-f32v-386j (MEDIUM). grype High/Critical 768 → 448 (fix-available 317 → 98). Upstream migrates `~/.hermes` state on first start; operators should back up the data volume before rolling.
- Accept Debian-unfixed CRITICALs that turned the scan-regression gate red on 29 of 50 published images (ci-nightly `check-strict` red 2026-12-18): perl `Module::Load` CVE-2026-151128/151129 (unfixed in trixie/forky/sid), curl CVE-2026-10536/11856/18924/19931/86414/8926/9079/92388 (fixed only in sid 8.24; affects build-time zig/rust builders only), mbedtls CVE-2026-115493/116375/116462 (unfixed in sid too; nextcloud-app-fpm-trixie). Four scratch images with `absence.os-cves` get dated waivers (perl is only in their builder-stage SBOM, verified by `docker export`); 20 other images get scan-baseline entries. App-level fixable CVEs (hermes, paperclip, uptime-kuma, prometheus UI deps) are NOT accepted here.
- **cosign v2.6.5 → v2.6.6** across every workflow (`build.yml`, `ci-branch.yml`, `ci-nightly.yml`) and `make tools`. Patches [GHSA-m887-h3mp-ww97](https://github.com/sigstore/cosign/security/advisories/GHSA-m887-h3mp-ww97) (attestation payload case-insensitivity) and [GHSA-vv3j-mww7-7h5p](https://github.com/sigstore/cosign/security/advisories/GHSA-vv3j-mww7-7h5p) (RFC3161 timestamp verified against a later signature), both MEDIUM. Stays on v2.x: the other two 2026-12-03 advisories affect only v3's bundle format. Consumer verify command unchanged.

### Fixed

- **Nightly upstream clones retry instead of hanging** (#279): `scripts/build-image.sh` caps each upstream source `git fetch` at 180 s (`GIT_NET_TIMEOUT`) and retries 3× with backoff; `test_FG_013`'s `ls-remote` is bounded + retried too. ci-nightly 50432194882 died on a single 300 s connect stall to github.com.
- **Acceptance build failures show their cause** (#280): 9 acceptance tests discarded `build-image.sh` stderr (`>/dev/null 2>&1`), swallowing FG-103's build-log tail; they now keep stderr.
- **ShellCheck SC2337 `grep -q` pipefail races** (#281): 161 `cmd | grep -q` sites (plus one in `shepherd-gates.yml`) rewritten to `grep … >/dev/null`, which drains input so pipefail can't report a SIGPIPE'd producer as a miss. CI now installs ShellCheck v0.12.0 (matching dev hosts) instead of apt's 0.9.x.
- **Nightly `verify-published` red on tags pending release**: a tag bumped on `dev` (hermes `:1.0.7`, node-exporter `:1.13`) is published only after the dev → main release, so the nightly (which runs on `dev`) failed `MANIFEST_UNKNOWN` for it. `scripts/verify-published.sh` now verifies `:latest` with a `::warning::` annotation — **only** when `main`'s `image.yaml` still carries a different tag. A tag that `main` already declares but GHCR lacks stays a hard failure.
- **Published-fleet scan triage (2026-12-18 audit, issue #274)**: `prometheus-scratch-trixie` now emits its SBOM from the runtime overlay (`syft scan dir:/out/`, i.e. prometheus + promtool buildinfo) instead of the whole source tree, whose `web/ui` pnpm lockfiles listed build-time-only cross-spawn / vite / websocket-driver CRITICALs that never ship (runtime export has zero `node_modules`). Baseline regenerated 5 → 0 CRITICALs; the stale GO-2026-6604 waiver (Debian go1.24 era; binaries are go1.27.5) removed. `uptime-kuma-slim-trixie` baseline regenerated, accepting two prod-dependency GHSAs: GHSA-ghv9-86vm-4v8m (cross-spawn 7.0.6 via redbean-node → glob; Windows-only) and GHSA-qmhq-mh7j-xr7c (mongodb 4.17.2, a direct upstream pin; fixed only in 7.8.0, upstream master still pins `~4.17.2`; affects `mongodb+srv://` monitors).
- **FG-104 follow-up — `make scan-published` false failures**: the first weekly audit run reported 8 of 14 red images with no finding at all. Parallel grype processes raced the cold vulnerability-DB download past scan-regression's 120 s timeout (an uncaught `TimeoutExpired`), and two images (hermes `:1.0.7`, node-exporter `:1.13`) were looked up under dev tags `main` has not published yet. The DB is now fetched once up front (`GRYPE_DB_AUTO_UPDATE=false` for the scans, 600 s per-image timeout), unpublished dev tags fall back to `:latest` with a note, and a failure without a CVE list prints its error tail. `scan-regression.py` gains `SCAN_REGRESSION_TAG` and `SCAN_REGRESSION_GRYPE_TIMEOUT`.
- **FG-103**: ci-nightly `check-strict` was red 5 of 6 nights (2026-12-06..11). Nightly now passes `GITHUB_TOKEN` like ci-branch/build, so the 9 build-time `api.github.com` release resolves are no longer unauthenticated, and `build-image.sh` prints the build-log tail on every failure. The new `Free runner disk` step + always() disk report address paperclip-full-trixie, the largest and last cold build, exhausting the runner's root disk. nginx-scratch-alpine's ready probe no longer accepts curl's `000` (the smoke raced nginx startup). Paperclip acceptance builds print their log tail on failure, and `smoke-server.sh` names the failing test. A dispatched ci-nightly now tests the dispatched ref. NEW CAPs `ci.nightly-disk-headroom`, `ci.nightly-github-api-auth`, `ci.nightly-diagnosable-builds`; EXT `test.smoke-server-helper`.

### Added

- **FG-104**: weekly version audit. `make check-versions` checks every hand-maintained pin against upstream releases in its track plus OSV and GitHub advisories. `make scan-published` runs the FG-019 scan-regression gate over every published digest. `version-audit.yml` runs both every Monday 05:00 UTC and opens a `version-audit` issue on findings. Runbook: `docs/specs/version-audit.md`. NEW CAPs `ci.version-audit-pins`, `ci.scan-published-fleet`, `ci.weekly-version-audit`.

### Changed

- **`github-runner-noble`: hadolint v2.16.1 → v2.17.0** (released 2026-12-18; flagged `behind` by the weekly version audit). Rule fixes only (DL3002 resolves `USER` inherited from a parent stage, DL3028, DL3060). PROMISES 0.4 → 0.5 for the version banner.
- **Routine upstream pin refresh (2026-12-18)**: `node-exporter-scratch-trixie` v1.12.1 → **v1.13.1** (tag `:1.12` → `:1.13`; v1.13.0 reverts `node_cpu_frequency_hertz` to its pre-#3318 behavior and deprecates `nvme_namespace_capacity_bytes`, no metric removals). `github-runner-noble`: hadolint v2.15.1 → v2.16.1, terraform 1.17.2 → 1.17.3 (rebuilt on Go 1.26.11), pip ansible-lint 26.11.1 / fastapi 0.168.3 / pytest-xdist 3.9.0 / ruff 0.17.8 (OSV clean before and after). `test_FG_085` now asserts version floors instead of exact pins so future routine bumps don't need a test edit.

## [v0.1.29] - 2026-12-07

### Changed

- repin shepherd reusable workflows to v0.13.6-rc10 (cfc330b)

## [v0.1.28] - 2026-12-07

### Added

- **FG-102**: `paperclip-full-trixie` gains the build/scan agent toolchain — `make` (Debian archive), `gitleaks` (8.x secrets scanner, downloaded + SHA256-verified in the builder stage, no third-party apt repo), and `zig` (COPY'd from the forge `builder/zig-trixie` image — first consumer of the reserved `BUILDER_ZIG_REF`, no second ziglang.org pin). Complements FG-100 (git/ssh) + FG-101 (curl/gh/rsync/jq). Full-variant only. NEW CAP `image.paperclip-dev-tools`; EXT `image.paperclip-full`.

## [v0.1.27] - 2026-12-06

### Added

- **FG-101**: `paperclip-full-trixie` completes its agent CLI toolset `git/curl/gh/ssh/rsync/jq` — adds `curl` + `rsync` + `jq` (Debian archive) and `gh` (GitHub CLI 2.x, downloaded + SHA256-verified in the builder stage, no third-party apt repo). git + ssh landed in FG-100. Full-variant only.

## [v0.1.25] - 2026-12-05

### Added

- **FG-099**: Rust language family (`pre-builder/rust-slim-trixie` + `builder/rust-trixie`) and the Paperclip core/full split — `paperclip-slim-trixie` (lean core) + `paperclip-full-trixie` (+ extras); both compile the native Runner on `builder/rust-trixie`.

### Changed

- raise `build.yml` `publish-derivatives` timeout 16 → 40 min for the fleet's
  heaviest derivative (`paperclip-slim-trixie`, ~6.4 GB with the agent-CLI
  extras); FG-038 range widened to match. (FG-098 follow-up)

## [v0.1.23] - 2026-12-05

### Added

- **FG-098 (Paperclip + Hermes control-plane images)**: two forge-signed L4
  images for the homelab mobile agent control plane — `paperclip-slim-trixie`
  (Paperclip control plane + PWA dashboard, built from `paperclipai/paperclip`
  source on `base/node-slim-trixie`, incl. the native Rust Runner + Python-CLI
  surface; serves against `postgres-slim-trixie:18`) and `hermes-app-trixie`
  (parasitic-upstream `FROM nousresearch/hermes-agent:v2026.8.13` + daily
  apt-upgrade). NEW CAPs `image.paperclip-slim`, `image.hermes-app-trixie`;
  EXT `arch.parasitic-upstream-runtime`, `build.from-node-source`.

## [v0.1.22] - 2026-12-05

### Changed

- widen `debian-slim-sid` size budget to base×2.0 to absorb rolling-tag
  drift on the sid base image, fixing the size-gate false positive (b0addd1)

## [v0.1.21] - 2026-12-01

### Changed

- repin shepherd reusable workflows to v0.13.6-rc8 (a115904)
- **SH-065 (hook-tier content alignment)**: converged forge's commit/push hook
  tiers to the fleet contract. `COMMIT_STEPS` is now `lint secret-scan-staged`
  (dropped the whole-repo `verify-sid-pins`/`verify-traceability` doc checks,
  which already run at push via `check-docs`); added the new
  `secret-scan-staged` Makefile target (gitleaks over the staged diff only,
  distinct from the full-repo scan). `PUSH_STEPS` is now `lint check-docs`
  (added the fast `lint` token; moved the heavy scope-aware acceptance tier,
  `check-smart-strict`, into `ci-branch` where it has registry access and a
  multi-minute budget instead of blocking every local push).
  `.pre-commit-config.yaml`'s commit stage now runs `make hook-commit`
  directly, and the `gitleaks-system` framework hook moved to pre-push-only
  (as the `--no-verify` bypass safety net), since staged secret coverage now
  comes from `COMMIT_STEPS`.

## [v0.1.20] - 2026-12-01

### Added

- **FG-097**: Fleet-standard `verify-changelog` target (shepherd SH-063) —
  wired into `check-docs` as a fifth sibling delegate alongside
  `verify-traceability`, `verify-sid-pins`, `verify-promises-version-bump`,
  and `verify-index-status`. This CHANGELOG.md is the gate's first subject.

## [v0.1.19] - Backfill

Historical summary of every `shipped` FG story up to the current release
train (see `docs/stories/INDEX.md` for exact story-to-detail links).

### Added — new images

- Python: `python-slim-trixie` (FG-001), `python-scratch-trixie` (FG-003,
  FG-009 hardening, FG-011 manylinux compat, FG-033 locale), Python 3.14
  bump (FG-032).
- Web/data services as `FROM scratch` runtimes: `nginx-scratch-trixie`
  (FG-006, FG-016 stream modules), `postgres-scratch-trixie` (FG-007,
  FG-026 pg18, FG-033 locale), `redis-scratch-trixie` (FG-027),
  `mosquitto-scratch-trixie` (FG-028).
- Observability stack: `node-exporter-scratch-trixie` (FG-034),
  `prometheus-scratch-trixie` (FG-035, FG-039/FG-040 UI asset fixes,
  FG-048 from-source rebuild), `alertmanager-scratch-trixie` (FG-036,
  FG-052 v0.35 UI rebuild), `ipmi-exporter-slim-trixie` / `-scratch-trixie`
  (FG-037, FG-043), `cadvisor-slim-trixie` (FG-044).
- Externally-sourced images (`source:` block mechanism, FG-012):
  `beaconry-scout`, `beaconry-hub` (FG-014), `beaconry-telegram-mock`
  (FG-015).
- Dev-tooling images: `uptime-kuma-slim-trixie` (FG-045),
  `ubuntu-slim-noble` + `github-runner-noble` (FG-051).
- Foundation/base tiers: `scratch-base-trixie` shared baseline (FG-005),
  the legacy forge-rooted per-language trixie builder images
  (FG-025, FG-046, FG-048), `debian-slim-trixie` pre-builder + first
  forge-rooted slim bases (FG-042), `builder/<lang>-trixie` tier migration
  (FG-071), `base/*-slim-trixie` siblings for debian/ubuntu/node (FG-077).
- `nextcloud-app-fpm-trixie` (FG-095) and `nextcloud-app-fpm-alpine`
  (FG-096) — PHP-FPM runtime-only ecosystem anchor.

### Added — pipeline, CI, and supply chain

- Per-image smoke test convention + `make test-images` (FG-002).
- Per-variant GHCR repos with a 4-tag family per publish (FG-004).
- `flip scout to ref: latest`, nightly re-resolve of upstream HEAD
  (FG-013).
- Image-to-image contracts: `PROMISES.yaml` / `EXPECTATIONS.yaml` +
  `make verify-contracts` (FG-010).
- Scope-aware pre-push gate `check-smart-strict` (FG-017), reused by CI PR
  gate (FG-018), later extended with a GHA acceptance matrix (FG-024) and
  buildx/grype caching (FG-021, FG-022).
- Regression scanning: new-CRITICAL diff vs committed scan-baseline.json
  with PROMISES-based waivers (FG-019), SBOM-embedded grype scans
  (FG-020).
- Per-image rebuild-skip stamps (FG-023).
- Explicit CI job timeouts across all workflows (FG-038).
- cosign pin bump v2.4.3 → v2.6.5, patching a HIGH verification-bypass CVE
  (FG-041); later moved to regex-based certificate-identity verification
  surviving default-branch flips (FG-094).
- `dev` → `main` promotion via auto-merge PR instead of direct push
  (FG-087).
- Dependency-graph auto-generation with semantic edge styling
  (FG-064, FG-076).

### Fixed

- `/hc`-based healthcheck sidecar pattern (FG-030) embedded directly into
  `nginx-scratch-trixie` / `python-scratch-trixie` as native HEALTHCHECK
  (FG-031).
- `prometheus-scratch-trixie` broken web UI (missing `/usr/share/
  prometheus/web/` and its symlinked JS asset targets) — FG-039, FG-040.

### Security

- `librt.so.1` ABI stub restoring manylinux wheel compatibility on
  `python-scratch-trixie` (FG-011).
- cosign CVE patch (FG-041, see above).
