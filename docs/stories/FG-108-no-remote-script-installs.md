---
id: FG-108
slug: no-remote-script-installs
status: shipped         # draft → ready → in-progress → shipped
owner: bboortz
created: 2026-12-24
---

# FG-108 — No remote script is ever piped to a shell

`scripts/install-anchore-tool.sh` wrapped Anchore's `curl … main/install.sh | sh` in a retry loop. CI called it for a few hours on 2026-11-08, then moved to `install-tool-from-docker.sh` (02a1465), and nothing has called it since. Deleting it (PR #304) removes the unused copy, but `make tools` still ran the same two unpinned `curl | sh` lines on developer machines, plus a cosign download with no checksum. This story removes the pattern everywhere and adds a gate so it can't come back.

## 9 canonical answers

1. **Who** — Forge maintainer setting up a workstation with `make tools`; reviewer or auditor checking how the scan and signing tools get installed.
2. **When** — A fresh workstation runs `make tools`; anyone adds an install step to a Makefile target, script, workflow or Dockerfile.
3. **What success looks like** — No file outside Markdown feeds a downloaded script to a shell; `make tools` installs syft, grype and cosign from the image references `build.yml` uses; `make test-fast` fails with `file:line` if the pattern returns.
4. **Urgency** — Correctness / supply-chain hygiene. No published image was affected: the wrapper had no callers and `make tools` only runs locally.
5. **Happy path** — `make tools` → each missing tool is extracted from its image into `~/.local/bin` → versions match what CI runs.
6. **Edge cases / failure modes** —
   - A tool is already on PATH: left alone, as before.
   - No docker on the machine: `make tools` fails at the first missing tool. Docker is already required for every build target.
   - The pipe is split over lines (`\` continuation, trailing `|`, a comment inside a Dockerfile `RUN`): the gate joins them first.
   - Other spellings (`sh -c "$(curl …)"`, `eval "$(curl …)"`, `bash <(curl …)`): also caught.
   - Legitimate pipes (`| jq`, `| tar`, `| shasum`): not flagged.
7. **Out of scope** — Pinning syft / grype by digest: CI and `make tools` both use `:latest`, so this story brings parity, not pinning. Scripts saved to disk and run in a second step, or piped to another interpreter such as `python3 -`: the gate doesn't detect these.
8. **How we know it's done** — see Gherkin below.
9. **Capabilities delivered or extended** —

   - NEW `arch.verify-no-pipe-to-shell` — `test-fast` gate that rejects a downloaded script fed straight to a shell.
   - NEW `tooling.make-tools-ci-parity` — `make tools` installs syft / grype / cosign from the same image references as `build.yml`.
   - EXT `ci.cosign-pin-drift-gate` — reads the Makefile's cosign pin in its new image-reference form.

## Gherkin acceptance

```
Scenario: the orphaned installer is gone
  Given the repository
  Then scripts/install-anchore-tool.sh does not exist
   And no Makefile, workflow, script or image refers to it

Scenario: the gate passes on this repo
  When scripts/verify-no-pipe-to-shell.py runs
  Then it exits 0

Scenario: the gate fires on a remote script fed to a shell
  Given a file with a pipe, continuation, sh -c, eval or process-substitution form
  When the gate runs
  Then it exits 1
   And the output names the file and line

Scenario: the gate ignores legitimate downloads
  Given a download piped to jq, tar or shasum, a comment, or Markdown prose
  When the gate runs
  Then it exits 0

Scenario: the gate is wired into test-fast
  Then test-fast depends on verify-no-pipe-to-shell

Scenario: make tools matches CI
  Given a machine without syft, grype or cosign
  When make tools runs
  Then all three are installed from the image references in build.yml
   And curl and wget are never called
   And a second run with the tools on PATH installs nothing

Scenario: the cosign pin check still covers the Makefile
  Given the Makefile cites a cosign version other than the expected pin
  When the FG-041 acceptance test runs
  Then it fails
```

## References

- Plan: `docs/plan/FG-108-no-remote-script-installs-plan.md`
- Red test: `tests/acceptance/test_FG_108_no-remote-script-installs.sh`
- Capabilities: see `docs/specs/CAPABILITIES.md`
