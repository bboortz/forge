# FG-109 — Plan: Claude loads memory files on demand, and none gets lost

**Story**: [`docs/stories/FG-109-claude-context-on-demand.md`](../stories/FG-109-claude-context-on-demand.md)
**Status**: shipped
**Branch**: `docs/claude-context-diet` (PR #303, which began as the context cut alone)

## Design delta

**Import only the core.** `code-quality.md` and `workflow.md` apply to every change, so they stay imported. `design-decisions.md`, `docker-standard.md`, `scratch-closures.md` and `supply-chain.md` move to the "Read on demand" table plus `.claude/rules/`.

**Widen the rules.** The first version of the PR had no pointer for the `Makefile`, `check-upstream-versions.py` (cosign pin), `install-tool-from-docker.sh`, or the tier-policy scripts (`verify-dockerfile-conformance.py`, `discover-images.sh` and others). Scan baselines and `PROMISES.yaml` pointed only at the Dockerfile notes, not at the CVE triage rules. The acceptance test holds a table of representative files and the notes they need.

**Add `scripts/verify-claude-context.py` to `test-fast`.** Memory and rule edits are Markdown, and `smart-check.sh` runs only `test-fast` on Markdown-only PRs, so an acceptance test alone would first fail on `dev`. `--for PATH` prints the notes a path leads to.

**Budget 24,000 bytes.** Launch context is about 20 KB now; the margin allows normal edits but not another imported note of the size moved here (12 KB and up).

## Alternatives rejected

- **Keep everything imported.** About 60 KB per session that most sessions don't use.
- **Rules only, no table.** Shell edits don't trigger rules, and planning happens before any file is opened.
- **Move the notes into `.claude/rules/` themselves.** Opening any image file would load 28 KB, and tests, scripts and specs refer to the `memory/` paths.
- **A live Claude session in CI.** Needs an API key, costs money and isn't deterministic. Checked by hand instead.

## Breaking changes

None. No image, tag, verify command or attestation changes.

## Merge plan

Standard gates. The Makefile change triggers the full acceptance matrix on the PR. No gate is waived.

## Rollout plan

Merge to `dev`; new Claude Code sessions pick it up at once. No image to publish. To undo, restore the `@memory/…` lines and raise the budget.

## Shipping evidence

`test` = `tests/acceptance/test_FG_109_claude-context-on-demand.sh`

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: launch context stays within budget | test § 1 | ✅ |
| Scenario: opening a file points at the memory it depends on | test § 2 (red on the PR's first rules) | ✅ |
| Scenario: the gate fires on drift | test § 3 | ✅ |
| Scenario: the gate is wired into test-fast | test § 4 | ✅ |
| Rules load in a real session | By hand 2026-12-24, Claude Code 2.1.358, `InstructionsLoaded` hook, four sessions: launch loaded only `CLAUDE.md` + 2 imports; reading `.github/workflows/version-audit.yml`, `Makefile`, `images/base/scratch-trixie/Dockerfile` and `scripts/discover-images.sh` each loaded exactly the matching rule | ✅ |
| CAP `docs.claude-context-on-demand` | test §§ 1-2 + `docs/specs/CAPABILITIES.md#docsclaude-context-on-demand` | ✅ |
| CAP `docs.verify-claude-context` | test §§ 1, 3, 4 + `docs/specs/CAPABILITIES.md#docsverify-claude-context` | ✅ |
| Build/scan/verify symmetry | No image built or changed | ✅ |
| Self-consistency: this story's own `CLAUDE.md` and `memory/` edits pass the gate | test § 1 | ✅ |
