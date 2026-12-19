#!/usr/bin/env python3
"""changelog-stamp.py — FG-105 release-notes stamping for CHANGELOG.md.

Subcommands:
  next-version --bump patch|minor|major
      Print the semver after the highest `vX.Y.Z` git tag in the current repo
      (tags, not ./VERSION, so an already-bumped but untagged VERSION can't
      skip a number).
  stamp --version X.Y.Z [--date YYYY-MM-DD] [--file CHANGELOG.md]
      Move the `## [Unreleased]` body under a new `## [vX.Y.Z] - <date>`
      heading (default date: today UTC), leaving an empty `## [Unreleased]`
      on top. Empty `###` subsections are dropped. Refuses (exit 1, file
      untouched) when Unreleased has no entries or the heading already exists.
  check-release --version X.Y.Z [--file CHANGELOG.md]
      Exit 0 only when `## [vX.Y.Z]` exists and `## [Unreleased]` has no
      entries — the ci-release preflight gate.

Driven by `make release-prep BUMP=…`; see CHANGELOG.md's preamble.
"""
from __future__ import annotations

import argparse
import datetime as dt
import re
import subprocess
import sys
from pathlib import Path

UNRELEASED = "## [Unreleased]"
SEMVER_TAG = re.compile(r"^v(\d+)\.(\d+)\.(\d+)$")


def _split(lines: list[str]) -> tuple[int, int]:
    """Return (index of the Unreleased heading, index of the next `## ` heading or EOF)."""
    try:
        start = next(i for i, l in enumerate(lines) if l.rstrip() == UNRELEASED)
    except StopIteration:
        sys.exit(f"changelog-stamp: no '{UNRELEASED}' heading")
    end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith("## ")), len(lines))
    return start, end


def _has_entries(body: list[str]) -> bool:
    return any(l.strip() and not re.match(r"^#{1,6}\s", l) for l in body)


def _has_heading(lines: list[str], version: str) -> bool:
    pat = re.compile(rf"^## \[v?{re.escape(version)}\](\s|$)")
    return any(pat.match(l) for l in lines)


def _drop_empty_subsections(body: list[str]) -> list[str]:
    out: list[str] = []
    i = 0
    while i < len(body):
        if body[i].startswith("### "):
            j = i + 1
            while j < len(body) and not body[j].startswith("### "):
                j += 1
            if _has_entries(body[i + 1:j]):
                out.extend(body[i:j])
            i = j
        else:
            out.append(body[i])
            i += 1
    while out and not out[0].strip():
        out.pop(0)
    while out and not out[-1].strip():
        out.pop()
    return out


def cmd_next_version(bump: str) -> int:
    tags = subprocess.run(["git", "tag", "--list", "v*"], capture_output=True, text=True, check=True).stdout.split()
    versions = [tuple(int(x) for x in m.groups()) for t in tags if (m := SEMVER_TAG.match(t))]
    major, minor, patch = max(versions) if versions else (0, 0, 0)
    if bump == "major":
        major, minor, patch = major + 1, 0, 0
    elif bump == "minor":
        minor, patch = minor + 1, 0
    else:
        patch += 1
    print(f"{major}.{minor}.{patch}")
    return 0


def cmd_stamp(path: Path, version: str, date: str) -> int:
    lines = path.read_text().split("\n")
    start, end = _split(lines)
    body = lines[start + 1:end]
    if _has_heading(lines, version):
        print(f"changelog-stamp: '## [v{version}]' already exists in {path}", file=sys.stderr)
        return 1
    if not _has_entries(body):
        print(f"changelog-stamp: '{UNRELEASED}' has no entries — nothing to release", file=sys.stderr)
        return 1
    stamped = [UNRELEASED, "", f"## [v{version}] - {date}", "", *_drop_empty_subsections(body), ""]
    path.write_text("\n".join(lines[:start] + stamped + lines[end:]))
    print(f"changelog-stamp: stamped [Unreleased] as [v{version}] - {date}")
    return 0


def cmd_check_release(path: Path, version: str) -> int:
    lines = path.read_text().split("\n")
    start, end = _split(lines)
    ok = True
    if not _has_heading(lines, version):
        print(f"changelog-stamp: no '## [v{version}]' heading — run `make release-prep` in a PR first", file=sys.stderr)
        ok = False
    if _has_entries(lines[start + 1:end]):
        print(f"changelog-stamp: '{UNRELEASED}' still has entries that v{version} would ship unstamped "
              "— run `make release-prep` again for the next version", file=sys.stderr)
        ok = False
    if ok:
        print(f"changelog-stamp: v{version} stamped, [Unreleased] empty")
    return 0 if ok else 1


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    nv = sub.add_parser("next-version")
    nv.add_argument("--bump", choices=["patch", "minor", "major"], required=True)
    st = sub.add_parser("stamp")
    st.add_argument("--version", required=True)
    st.add_argument("--date", default=dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%d"))
    st.add_argument("--file", type=Path, default=Path("CHANGELOG.md"))
    cr = sub.add_parser("check-release")
    cr.add_argument("--version", required=True)
    cr.add_argument("--file", type=Path, default=Path("CHANGELOG.md"))
    a = ap.parse_args()
    for v in [getattr(a, "version", None)]:
        if v is not None and not re.fullmatch(r"\d+\.\d+\.\d+", v):
            ap.error(f"--version must be X.Y.Z (no leading v), got {v!r}")
    if a.cmd == "next-version":
        return cmd_next_version(a.bump)
    if a.cmd == "stamp":
        return cmd_stamp(a.file, a.version, a.date)
    return cmd_check_release(a.file, a.version)


if __name__ == "__main__":
    sys.exit(main())
