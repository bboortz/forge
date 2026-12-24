#!/usr/bin/env python3
"""FG-109 — keep Claude's launch context small and every memory/ file reachable.

`@imports` in CLAUDE.md load in full in every session. This gate fails when:
  * CLAUDE.md plus its imports exceed BUDGET bytes, or an import is missing;
  * a memory/ file is neither imported nor both listed in CLAUDE.md and
    pointed at by a path-scoped .claude/rules/ file;
  * a rule has no `paths:` (it would load at launch), has a glob matching no
    tracked file, or names a memory/ file that doesn't exist.

--for PATH prints the memory/ files the rules point at for PATH.
"""
import re
import subprocess
import sys
from pathlib import Path

BUDGET = 24_000  # bytes; 80 KB before FG-109, about 20 KB after
INDEX = "memory/MEMORY.md"  # table of contents, not content
MEMORY_REF = re.compile(r"`(memory/[\w-]+\.md)`")


def imports(text):
    """@paths outside fenced blocks and code spans."""
    text = re.sub(r"^```.*?^```", "", text, flags=re.M | re.S)
    text = re.sub(r"`[^`\n]*`", "", text)
    return re.findall(r"(?:^|\s)@([\w./-]+\.md)\b", text)


def glob_regex(glob):
    if set(glob) & set("{}[]?"):
        raise ValueError(f"glob {glob!r}: this check only understands * and **")
    out = ""
    for token in re.split(r"(\*\*/|\*\*|\*)", glob):
        out += {"**/": "(?:.*/)?", "**": ".*", "*": "[^/]*"}.get(token, re.escape(token))
    return re.compile(out)


def load_rules(root):
    """[(file name, globs, memory files named in the body)]"""
    rules = []
    for path in sorted((root / ".claude/rules").rglob("*.md")):
        text = path.read_text()
        front = re.match(r"---\n(.*?)\n---\n", text, re.S)
        block = re.search(r"^paths:\n((?:\s+- .+\n?)+)", front[1], re.M) if front else None
        globs = [g.strip().strip("\"'") for g in re.findall(r"- (.+)", block[1])] if block else []
        body = text[front.end():] if front else text
        rules.append((str(path.relative_to(root)), globs, set(MEMORY_REF.findall(body))))
    return rules


def check(root, tracked, rules):
    errors, eager, queue = [], {}, ["CLAUDE.md"]
    while queue:
        name = queue.pop()
        if name in eager:
            continue
        path = root / name
        if not path.is_file():
            errors.append(f"@{name} is imported but doesn't exist")
            continue
        text = path.read_text()
        eager[name] = len(text.encode())
        for target in imports(text):
            resolved = (path.parent / target).resolve()
            local = resolved.is_relative_to(root)
            # Imports resolve from the importing file; memory/ also gets a root lookup.
            if not resolved.is_file() and (root / target).is_file():
                resolved, local = root / target, True
            queue.append(str(resolved.relative_to(root)) if local else str(resolved))

    size = sum(eager.values())
    if size > BUDGET:
        listing = ", ".join(f"{n} {s}" for n, s in sorted(eager.items(), key=lambda i: -i[1]))
        errors.append(f"launch context is {size} bytes, budget {BUDGET}: {listing}")

    pointed = set()
    for name, globs, refs in rules:
        pointed |= refs
        if not globs:
            errors.append(f"{name}: no paths: list, so it loads at launch")
        for glob in globs:
            if not any(glob_regex(glob).fullmatch(f) for f in tracked):
                errors.append(f"{name}: glob {glob!r} matches no tracked file")
        errors += [f"{name}: points at missing {r}" for r in sorted(refs) if not (root / r).is_file()]

    listed = set(MEMORY_REF.findall((root / "CLAUDE.md").read_text()))
    errors += [f"CLAUDE.md: points at missing {r}" for r in sorted(listed) if not (root / r).is_file()]
    for path in sorted((root / "memory").glob("*.md")):
        name = str(path.relative_to(root))
        if name == INDEX or name in eager:
            continue
        if name not in listed:
            errors.append(f"{name}: neither imported nor listed in CLAUDE.md")
        if name not in pointed:
            errors.append(f"{name}: not imported, and no .claude/rules/ file points at it")
    return errors, size


def main(argv):
    def git(*args):
        return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout

    root = Path(git("rev-parse", "--show-toplevel").strip()).resolve()
    rules = load_rules(root)
    try:
        if len(argv) == 2 and argv[0] == "--for":
            found = {r for _, globs, refs in rules for r in refs
                     if any(glob_regex(g).fullmatch(argv[1]) for g in globs)}
            print("\n".join(sorted(found)))
            return 0
        errors, size = check(root, git("-C", str(root), "ls-files").splitlines(), rules)
    except ValueError as err:
        errors, size = [str(err)], 0
    if errors:
        print("✗ verify-claude-context:", file=sys.stderr)
        print("\n".join(f"  {e}" for e in errors), file=sys.stderr)
        print("  See docs/stories/FG-109-claude-context-on-demand.md.", file=sys.stderr)
        return 1
    print(f"verify-claude-context: ok ({size}/{BUDGET} bytes at launch, {len(rules)} rule(s))")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
