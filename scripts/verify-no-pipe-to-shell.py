#!/usr/bin/env python3
"""FG-108 — fail if any file downloads a script and feeds it to a shell.

Such a script runs unread, at whatever version the URL serves that minute,
with no checksum. Tools come from scripts/install-tool-from-docker.sh, a
distro package, or a pinned download with a committed SHA256 instead.

Scans tracked + untracked-but-not-ignored files, except Markdown (prose may
name the pattern). Lines joined by a trailing `\\` or `|` are read as one
command; whole-line comments are skipped. Zero network cost.
"""
import re
import subprocess
import sys
from pathlib import Path

FETCH = r"\b(?:curl|wget)\b"
SHELL = r"(?:\S*/)?(?:ba|da|z|k|a)?sh(?![\w.-])"
SUBST = r"[\"']?(?:\$\(|`)\s*"

PATTERNS = [
    # <fetch> ... | [sudo] sh, without crossing into another command
    re.compile(rf"{FETCH}(?:(?!&&|\|\||;).)*?\|\s*(?:sudo\s+(?:-\S+\s+)*)?{SHELL}"),
    # sh -c "$(<fetch> ...)"
    re.compile(rf"{SHELL}\s+(?:-\w+\s+)*-\w*c\s+{SUBST}{FETCH}"),
    # eval "$(<fetch> ...)"
    re.compile(rf"\beval\s+{SUBST}{FETCH}"),
    # sh <(<fetch> ...) / source <(<fetch> ...)
    re.compile(rf"(?:{SHELL}|\bsource|(?:^|\s)\.)\s+(?:-\S+\s+)*<\(\s*{FETCH}"),
]


def commands(text):
    """Yield (first line number, joined command)."""
    start, parts = 0, []
    for number, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if stripped.startswith("#"):
            continue  # a comment doesn't end a Dockerfile continuation
        if not parts:
            start = number
        parts.append(stripped.removesuffix("\\"))
        if not stripped.endswith(("\\", "|")):
            yield start, " ".join(parts)
            parts = []
    if parts:
        yield start, " ".join(parts)


def main():
    def git(*args):
        return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout

    root = Path(git("rev-parse", "--show-toplevel").strip())
    listed = git("-C", str(root), "ls-files", "-z", "--cached", "--others", "--exclude-standard")
    files = [f for f in sorted(set(listed.split("\0"))) if f and not f.endswith(".md")]

    hits = []
    for name in files:
        path = root / name
        if not path.is_file():  # deleted in the working tree, or a submodule
            continue
        for number, command in commands(path.read_text(errors="ignore")):
            if any(p.search(command) for p in PATTERNS):
                hits.append(f"  {name}:{number}: {command[:160]}")

    if hits:
        print("✗ verify-no-pipe-to-shell: remote script fed straight to a shell:", file=sys.stderr)
        print("\n".join(hits), file=sys.stderr)
        print("  Fix: use scripts/install-tool-from-docker.sh, a distro package, or a pinned\n"
              "  download checked against a committed SHA256.\n"
              "  See docs/stories/FG-108-no-remote-script-installs.md.", file=sys.stderr)
        return 1
    print(f"verify-no-pipe-to-shell: ok ({len(files)} files scanned)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
