# FG-108 — Plan: No remote script is ever piped to a shell

**Story**: [`docs/stories/FG-108-no-remote-script-installs.md`](../stories/FG-108-no-remote-script-installs.md)
**Status**: shipped
**Branch**: `slob/drop-install-anchore-tool` (PR #304, which began as the deletion alone)

## Design delta

**Delete `scripts/install-anchore-tool.sh`.** No callers since 02a1465 (2026-11-08).

**`make tools` reuses `scripts/install-tool-from-docker.sh`.** syft, grype and cosign come from the image references `build.yml` uses. That drops two unpinned `main/install.sh | sh` runs and the checksum-less cosign download, which was also hard-coded to amd64. The acceptance test compares the references with `build.yml`, so the two can't drift apart.

**Add `scripts/verify-no-pipe-to-shell.py` to `test-fast`.** It scans tracked and untracked files except Markdown, joins continued lines, skips comment lines, and matches pipe, `sh -c`, `eval` and process-substitution forms. Python because a line-based `git grep` misses a pipe split across lines, which is the usual Dockerfile layout. There is no allowlist: the test assembles its sentinels from variables.

**FG-041 reads the Makefile's image reference.** Its cosign pin check matched only the Makefile's old download URL. Without this change it would have kept passing while no longer checking the Makefile.

## Alternatives rejected

- **Delete the script only.** Leaves the same `curl | sh` in the copy people actually run.
- **Pin `install.sh` to a tag with a committed SHA256.** The script then downloads a release binary, so each bump means maintaining a second pin for tools CI takes from Docker Hub anyway.
- **Pull syft from `mirror/syft`.** It's Forge-signed, but CI installs `anchore/syft`; parity matters more here. Moving both is a separate change.
- **A general orphan-script gate.** A check on 2026-12-24 found no other unreferenced file under `scripts/`, so it isn't worth a gate yet.

## Breaking changes

None for consumers. For maintainers, `make tools` now needs docker, which every build target already needs.

## Merge plan

Standard gates. The Makefile change triggers the full acceptance matrix on the PR. No gate is waived.

## Rollout plan

Merge to `dev`; ships with the next release. No image changes, so there is nothing to publish.

## Shipping evidence

`test` = `tests/acceptance/test_FG_108_no-remote-script-installs.sh`

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: the orphaned installer is gone | test § 1 | ✅ |
| Scenario: the gate passes on this repo | test § 2 | ✅ |
| Scenario: the gate fires on a remote script fed to a shell | test § 3 | ✅ |
| Scenario: the gate ignores legitimate downloads | test § 4 | ✅ |
| Scenario: the gate is wired into test-fast | test § 5 | ✅ |
| Scenario: make tools matches CI | test § 6 (docker stubbed); real pulls run by hand 2026-12-24: syft 1.58.0, grype 0.124.0, cosign v2.6.6 | ✅ |
| Scenario: the cosign pin check still covers the Makefile | `tests/acceptance/test_FG_041_cosign-v2.6.5-pin.sh` § 1; checked by hand 2026-12-24 with a changed Makefile pin | ✅ |
| CAP `arch.verify-no-pipe-to-shell` | test §§ 2-5 + `docs/specs/CAPABILITIES.md#archverify-no-pipe-to-shell` | ✅ |
| CAP `tooling.make-tools-ci-parity` | test § 6 + `docs/specs/CAPABILITIES.md#toolingmake-tools-ci-parity` | ✅ |
| CAP `ci.cosign-pin-drift-gate` (EXT) | `tests/acceptance/test_FG_041_cosign-v2.6.5-pin.sh` § 1 | ✅ |
| Build/scan/verify symmetry | No image built or changed | ✅ |
| Self-consistency: the new gate, test and script pass the gate without an allowlist | test § 2 | ✅ |
