---
id: FG-109
slug: claude-context-on-demand
status: shipped         # draft → ready → in-progress → shipped
owner: bboortz
created: 2026-12-24
---

# FG-109 — Claude loads memory files on demand, and none gets lost

`CLAUDE.md` imported six `memory/` files with `@`. Imports load in full at launch, so every session started with about 80 KB of project context, needed or not. PR #303 cut that to about 20 KB by importing only the core files and pointing at the rest from a table and path-scoped `.claude/rules/`. The risk moves: a note that isn't loaded and isn't pointed at is silently ignored. This story makes sure the pointers cover the files that depend on each note, and adds a gate so that stays true.

## 9 canonical answers

1. **Who** — Forge maintainer working with Claude Code; Claude itself, which needs the locked decisions and CVE triage rules at the moment they apply.
2. **When** — Every session start; whenever a file governed by a `memory/` note is opened; whenever someone adds, moves or imports a `memory/` file.
3. **What success looks like** — Launch context under 24,000 bytes; opening a governed file loads a rule naming the right note; `make test-fast` fails if the budget is exceeded or a note loses its pointers.
4. **Urgency** — Quality of life for context size; correctness for the pointers (a missed CVE triage rule or locked decision leads to wrong changes).
5. **Happy path** — Session starts with `CLAUDE.md`, `code-quality.md` and `workflow.md` → Claude opens `images/<name>/scan-baseline.json` → `.claude/rules/supply-chain.md` loads → Claude reads `memory/supply-chain.md` before accepting a CVE.
6. **Edge cases / failure modes** —
   - A file changed only through a shell command (`sed -i`) doesn't trigger a rule. The table in `CLAUDE.md` covers this, and says so.
   - A rule without `paths:` loads at launch: the gate rejects it.
   - A renamed or deleted file leaves a glob matching nothing: the gate rejects it.
   - A new `memory/` file without a table row and a rule: the gate rejects it.
   - Growth through a nested import: counted against the budget.
7. **Out of scope** — Shortening the `memory/` files; user-level `~/.claude` context; proving that Claude follows a pointer once it's loaded.
8. **How we know it's done** — see Gherkin below.
9. **Capabilities delivered or extended** —

   - NEW `docs.claude-context-on-demand` — core notes load at launch, the rest through a table and path-scoped rules.
   - NEW `docs.verify-claude-context` — `test-fast` gate on the launch budget and on every note's pointers.

## Gherkin acceptance

```
Scenario: launch context stays within budget
  Given CLAUDE.md and everything it imports
  When scripts/verify-claude-context.py runs
  Then the total is at most 24000 bytes and it exits 0

Scenario: opening a file points at the memory it depends on
  Given a baseline, PROMISES, workflow, Makefile, tier-policy script, spec or Dockerfile
  When the rules are matched against its path
  Then they name the memory/ file that governs it

Scenario: the gate fires on drift
  Given an exceeded budget, a missing import, an unreachable memory file,
        a dead glob, a dangling pointer or a rule without paths
  When the gate runs
  Then it exits 1
   And the message names the problem

Scenario: the gate is wired into test-fast
  Then test-fast depends on verify-claude-context
```

## References

- Plan: `docs/plan/FG-109-claude-context-on-demand-plan.md`
- Red test: `tests/acceptance/test_FG_109_claude-context-on-demand.sh`
- Capabilities: see `docs/specs/CAPABILITIES.md`
- [How Claude Code loads memory and rules](https://code.claude.com/docs/en/memory)
