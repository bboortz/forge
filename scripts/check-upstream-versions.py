#!/usr/bin/env python3
# FG-104 — weekly version audit: are Forge's hand-maintained pins current
# and free of known advisories?
#
# One declarative registry (PINS below) of every version the repo pins by
# hand. For each pin we read the CURRENT value out of the file that owns it,
# fetch upstream's released versions, and classify:
#
#   ok               current is the newest release in its track
#   behind           a newer release exists in the SAME track (patch/minor of
#                    the same major, or same 0.x line) — routine bump due
#   vulnerable       OSV lists an advisory against the pinned version
#   major-available  only a newer LINE exists (new major, new LTS, new
#                    Python/Postgres/PHP release line) — a deliberate story,
#                    reported but never failing
#   error            upstream lookup failed
#
# Floating pins (`:latest`, empty *_VERSION ARGs resolved at build time,
# `debian:trixie-slim`, `alpine:3`, `rust:1`) are NOT here: the daily
# --pull rebuild already keeps them current. GitHub Actions SHAs are owned
# by dependabot (github-actions ecosystem).
#
# Usage:
#   scripts/check-upstream-versions.py              live audit (network)
#   scripts/check-upstream-versions.py --list       registry + current values, offline
#   scripts/check-upstream-versions.py --fixture F  offline audit; F is JSON
#       {"versions": {"<pin>": ["1.2.3", ...]}, "advisories": {"<pin>": ["GHSA-..."]}}
#       pins absent from F are treated as up to date with no advisories.
#
# Exit: 0 all ok / major-available only; 1 any behind / vulnerable / error.
# GITHUB_TOKEN (optional) lifts the GitHub API rate limit.

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
UA = "forge-version-audit"


@dataclass
class Pin:
    name: str
    file: str                       # repo-relative file holding the pin
    regex: str                      # first capture group = current version
    source: str                     # github:<o/r> | dockerhub:<repo>:<tag-re> | pypi:<pkg> | zig
    track: str = "major"            # major (same major / same 0.x line) | line
    osv: tuple[str, str] | None = None   # (ecosystem, package) for OSV
    line_filter: str | None = None  # line pins: "even" (Node LTS) | "lts-ubuntu"
    unsupported_after: int | None = None  # line pins: >= N lines behind newest → behind
    gh_advisories: str | None = None  # <owner/repo> whose GitHub security advisories apply
    accepted: dict[str, str] = field(default_factory=dict)  # advisory id → why it is accepted
    note: str = ""
    current: str = field(default="?", init=False)


PINS: list[Pin] = [
    # --- CI / signing tooling ------------------------------------------------
    Pin("cosign", ".github/workflows/build.yml", r"projectsigstore/cosign:v(\d+\.\d+\.\d+)",
        "github:sigstore/cosign", osv=("Go", "github.com/sigstore/cosign/v2"),
        gh_advisories="sigstore/cosign",
        accepted={"GHSA-wfqv-66vq-46rm": "LOW; fixed only in v3 (3.0.5), never on v2 — rides the "
                  "2027-05-17 v3 migration review in memory/supply-chain.md"},
        note="v2 line by policy (memory/supply-chain.md); v3 is a review-date decision"),
    Pin("shellcheck", "scripts/install-shellcheck.sh", r'^SHELLCHECK_VERSION="v(\d+\.\d+\.\d+)"',
        "github:koalaman/shellcheck",
        note="CI lint (#281); bump SHELLCHECK_SHA256 together with it"),
    # --- tools baked into images --------------------------------------------
    Pin("hadolint", "images/github-runner-noble/Dockerfile", r"^ARG HADOLINT_VERSION=v(\S+)",
        "github:hadolint/hadolint",
        note="CI lints with the same version: bump the image tag in ci-branch.yml + ci-nightly.yml together with it"),
    Pin("terraform", "images/github-runner-noble/Dockerfile", r"^ARG TERRAFORM_VERSION=v?(\S+)",
        "github:hashicorp/terraform", osv=("Go", "github.com/hashicorp/terraform"),
        gh_advisories="hashicorp/terraform"),
    Pin("node_exporter", "images/node-exporter-scratch-trixie/Dockerfile", r"^ARG NODE_EXPORTER_VERSION=v(\S+)",
        "github:prometheus/node_exporter", osv=("Go", "github.com/prometheus/node_exporter"),
        gh_advisories="prometheus/node_exporter"),
    Pin("ergo", "images/ergo-scratch-trixie/Dockerfile", r"^ARG ERGO_VERSION=v(\S+)",
        "github:ergochat/ergo", osv=("Go", "github.com/ergochat/ergo"),
        gh_advisories="ergochat/ergo",
        note="read CHANGELOG for config + datastore changes; bump image.yaml tag with the minor"),
    Pin("gosu", "images/postgres-slim-trixie/Dockerfile", r"^ARG GOSU_VERSION=(\S+)",
        "github:tianon/gosu"),
    Pin("zig", "images/pre-builder/zig-slim-trixie/Dockerfile", r"^ARG ZIG_VERSION=(\S+)",
        "zig", note="bump ZIG_SHA256 together with ZIG_VERSION"),
    Pin("hermes-agent", "images/hermes-app-trixie/Dockerfile", r"^FROM nousresearch/hermes-agent:v(\S+)",
        r"dockerhub:nousresearch/hermes-agent:^v(\d+\.\d+\.\d+)$", osv=("PyPI", "hermes-agent"), gh_advisories="NousResearch/hermes-agent",
        accepted={"GHSA-2x44-5wj9-476c": "false positive: range <= 1.0.8 counts release tags, but the pip version stays "
                  "1.0.6 at v1.1.3; fix c8e789e7 ships since v1.1.0. Remove once pyproject.toml is > 1.0.8"},
        note="docker tag != pip version; OSV checked against pyproject.toml at the tag"),
    # --- Docker Hub anchors pinned to a release LINE (tag floats inside it) --
    Pin("golang", "images/pre-builder/go-slim-trixie/Dockerfile", r"^FROM golang:(\d+\.\d+)-trixie",
        r"dockerhub:library/golang:^(\d+\.\d+)-trixie$", track="line", unsupported_after=2,
        note="Go supports the two newest minors only"),
    Pin("node", "images/pre-builder/node-slim-trixie/Dockerfile", r"^FROM node:(\d+)-trixie-slim",
        r"dockerhub:library/node:^(\d+)-trixie-slim$", track="line", line_filter="even",
        note="even majors = LTS"),
    Pin("python", "images/pre-builder/python-slim-trixie/Dockerfile", r"^FROM python:(\d+\.\d+)-slim-trixie",
        r"dockerhub:library/python:^(\d+\.\d+)-slim-trixie$", track="line"),
    Pin("postgres", "images/postgres-slim-trixie/Dockerfile", r"^FROM postgres:(\d+)\s*$",
        r"dockerhub:library/postgres:^(\d+)$", track="line",
        note="major = on-disk format change; needs pg_upgrade story"),
    Pin("php", "images/pre-builder/php-fpm-trixie/Dockerfile", r"^FROM php:(\d+\.\d+)-fpm-trixie",
        r"dockerhub:library/php:^(\d+\.\d+)-fpm-trixie$", track="line"),
    Pin("nextcloud", "images/nextcloud-app-fpm-alpine/Dockerfile", r"^FROM nextcloud:(\d+)-fpm-alpine",
        r"dockerhub:library/nextcloud:^(\d+)-fpm-alpine$", track="line"),
    Pin("ubuntu", "images/pre-builder/ubuntu-slim-noble/Dockerfile", r"^FROM ubuntu:(\d+\.\d+)",
        r"dockerhub:library/ubuntu:^(\d+\.04)$", track="line", line_filter="lts-ubuntu",
        note="LTS only (even-year .04)"),
]

# github-runner-noble's vendored Python dev deps — one pin per line.
_REQ = "images/github-runner-noble/requirements-dev.txt"
for _m in re.finditer(r"^([A-Za-z0-9_.-]+)==(\S+)", (REPO_ROOT / _REQ).read_text(), re.M):
    PINS.append(Pin(f"pip:{_m.group(1)}", _REQ, rf"^{re.escape(_m.group(1))}==(\S+)",
                    f"pypi:{_m.group(1)}", osv=("PyPI", _m.group(1))))


# --- version helpers ---------------------------------------------------------

def vtuple(v: str) -> tuple[int, ...]:
    return tuple(int(x) for x in re.findall(r"\d+", v))


def is_stable(v: str) -> bool:
    return re.fullmatch(r"v?\d+(\.\d+)*", v) is not None


def track_key(v: str) -> tuple[int, ...]:
    t = vtuple(v)
    return t[:1] if t and t[0] > 0 else t[:2]


def lines_filter(versions: list[str], how: str | None) -> list[str]:
    if how == "even":
        return [v for v in versions if vtuple(v)[0] % 2 == 0]
    if how == "lts-ubuntu":
        return [v for v in versions if vtuple(v)[0] % 2 == 0 and v.endswith(".04")]
    return versions


# --- upstream lookups (live mode) --------------------------------------------

def _get(url: str, data: bytes | None = None, raw: bool = False) -> object:
    headers = {"User-Agent": UA, "Accept": "application/json"}
    token = os.environ.get("GITHUB_TOKEN")
    if token and url.startswith("https://api.github.com/"):
        headers["Authorization"] = f"Bearer {token}"
    if data is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers)
    with urllib.request.urlopen(req, timeout=30) as r:  # noqa: S310 — fixed https hosts
        body = r.read().decode()
    return body if raw else json.loads(body)


def upstream_versions(pin: Pin) -> list[str]:
    kind, _, arg = pin.source.partition(":")
    if kind == "github":
        rels = _get(f"https://api.github.com/repos/{arg}/releases?per_page=100")
        return [r["tag_name"].lstrip("v") for r in rels
                if not r["draft"] and not r["prerelease"] and is_stable(r["tag_name"])]
    if kind == "dockerhub":
        repo, _, tag_re = arg.partition(":")
        rx = re.compile(tag_re)
        out: set[str] = set()
        url: str | None = f"https://hub.docker.com/v2/repositories/{repo}/tags?page_size=100&ordering=last_updated"
        for _ in range(10):
            if not url:
                break
            page = _get(url)
            for t in page.get("results", []):
                m = rx.match(t["name"])
                if m:
                    out.add(m.group(1))
            url = page.get("next")
        return sorted(out, key=vtuple)
    if kind == "pypi":
        rel = _get(f"https://pypi.org/pypi/{arg}/json")["releases"]
        return [v for v, files in rel.items() if is_stable(v) and files and not all(f.get("yanked") for f in files)]
    if kind == "zig":
        return [k for k in _get("https://ziglang.org/download/index.json") if is_stable(k)]
    raise ValueError(f"unknown source {pin.source}")


def osv_version(pin: Pin) -> str:
    if pin.name == "hermes-agent":
        txt = _get(f"https://raw.githubusercontent.com/NousResearch/hermes-agent/v{pin.current}/pyproject.toml", raw=True)
        m = re.search(r'^version\s*=\s*"([^"]+)"', str(txt), re.M)
        if not m:
            raise ValueError("no version in hermes-agent pyproject.toml")
        return m.group(1)
    return pin.current


def in_range(version: str, rng: str) -> bool:
    """GitHub advisory range, e.g. '>= 0.21.6, < 0.23.2' or '<= 1.0.0'.
    Repo-level advisories (no package ecosystem) use free text instead; ergo's
    2026-12-27 GHSAs wrote 'v2.0.0-v2.19.1' (inclusive). A bare 'v2.18.0' is
    read literally as '= 2.18.0'."""
    v = vtuple(version)
    m = re.match(r"\s*v?([\d.]+)\s*-\s*v?([\d.]+)\s*$", rng)
    if m:
        return vtuple(m.group(1)) <= v <= vtuple(m.group(2))
    for clause in rng.split(","):
        m = re.match(r"\s*(>=|<=|>|<|=)?\s*v?([\d.]+)\s*$", clause)
        if not m:
            return False
        op, bound = m.group(1) or "=", vtuple(m.group(2))
        ok = {">=": v >= bound, "<=": v <= bound, ">": v > bound, "<": v < bound, "=": v == bound}[op]
        if not ok:
            return False
    return True


def advisories(pin: Pin) -> list[str]:
    """OSV + (optionally) the upstream repo's GitHub security advisories.
    OSV lags GitHub by days-to-weeks for some ecosystems (cosign's 2026-12-03
    GHSAs were absent from OSV on 2026-12-18), so both sources are consulted."""
    if not pin.osv:
        return []
    eco, pkg = pin.osv
    ver = osv_version(pin)
    q = json.dumps({"package": {"name": pkg, "ecosystem": eco}, "version": ver}).encode()
    ids = []
    for v in _get("https://api.osv.dev/v1/query", data=q).get("vulns", []):
        ghsa = [a for a in [v["id"], *v.get("aliases", [])] if a.startswith("GHSA-")]
        ids.append(ghsa[0] if ghsa else v["id"])
    if pin.gh_advisories:
        base = re.sub(r"/v\d+$", "", pkg)
        for a in _get(f"https://api.github.com/repos/{pin.gh_advisories}/security-advisories?per_page=100"):
            if a.get("state") not in (None, "published"):
                continue
            for vul in a.get("vulnerabilities") or []:
                # An empty package name is a repo-level advisory: it is about
                # the repo itself (ergo, 2026-12-27), so it applies to the pin.
                name = (vul.get("package") or {}).get("name") or ""
                if name in (pkg, base, "") and vul.get("vulnerable_version_range") \
                        and in_range(ver, vul["vulnerable_version_range"]):
                    ids.append(a["ghsa_id"])
    return sorted(set(ids))


# --- classification ------------------------------------------------------------

def read_current(pin: Pin) -> None:
    path = REPO_ROOT / pin.file
    m = re.search(pin.regex, path.read_text(), re.M) if path.exists() else None
    pin.current = m.group(1) if m else "?"


def classify(pin: Pin, versions: list[str], advs: list[str]) -> tuple[str, str, str]:
    """→ (status, latest-shown, notes)"""
    acc = [a for a in advs if a in pin.accepted]
    advs = [a for a in advs if a not in pin.accepted]
    st, latest, notes = _classify(pin, versions, advs)
    if acc:
        notes = "; ".join(filter(None, [notes] + [f"accepted {a}: {pin.accepted[a]}" for a in acc]))
    return st, latest, notes


def _classify(pin: Pin, versions: list[str], advs: list[str]) -> tuple[str, str, str]:
    cur = vtuple(pin.current)
    if pin.track == "line":
        cands = sorted({v for v in lines_filter(versions, pin.line_filter)} | {pin.current}, key=vtuple)
        newer = [v for v in cands if vtuple(v) > cur]
        if advs:
            return "vulnerable", cands[-1], ", ".join(advs)
        if pin.unsupported_after and len(newer) >= pin.unsupported_after:
            return "behind", cands[-1], f"{len(newer)} newer lines — pinned line out of upstream support"
        if newer:
            return "major-available", newer[-1], pin.note
        return "ok", pin.current, ""
    stable = [v for v in versions if is_stable(v)]
    calver = cur and cur[0] >= 2000
    if pin.name == "hermes-agent":
        stable = [v for v in stable if vtuple(v)[0] < 2000]   # upstream left CalVer for semver
    same = [v for v in stable if calver or track_key(v) == track_key(pin.current)]
    best = max(same + [pin.current], key=vtuple) if not calver else max(same or [pin.current], key=vtuple)
    newest = max(stable + [pin.current], key=vtuple)
    if advs:
        return "vulnerable", best, ", ".join(advs)
    if calver and same:
        return "behind", best, "upstream moved from CalVer to semver"
    if vtuple(best) > cur:
        return "behind", best, pin.note
    if vtuple(newest) > cur:
        return "major-available", newest, pin.note
    return "ok", pin.current, ""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--list", action="store_true", help="print registry + current values, offline")
    ap.add_argument("--fixture", type=Path, help="offline audit against a JSON fixture")
    args = ap.parse_args()

    for p in PINS:
        read_current(p)

    if args.list:
        for p in PINS:
            print(f"{p.name} {p.current} {p.file}")
        return 0 if all(p.current != "?" for p in PINS) else 1

    fixture = json.loads(args.fixture.read_text()) if args.fixture else None
    rows, bad = [], 0
    for p in PINS:
        try:
            if p.current == "?":
                raise ValueError(f"cannot extract current value from {p.file}")
            if fixture is not None:
                versions = fixture.get("versions", {}).get(p.name, [p.current])
                advs = fixture.get("advisories", {}).get(p.name, [])
            else:
                versions = upstream_versions(p)
                advs = advisories(p)
            status, latest, notes = classify(p, versions, advs)
        except (urllib.error.URLError, ValueError, KeyError, TimeoutError, json.JSONDecodeError) as e:
            status, latest, notes = "error", "?", str(e)[:120]
        if status in ("behind", "vulnerable", "error"):
            bad += 1
        rows.append((p.name, p.current, status, latest, notes, p.file))

    print("| pin | current | status | latest | notes | file |")
    print("|---|---|---|---|---|---|")
    order = {"vulnerable": 0, "error": 1, "behind": 2, "major-available": 3, "ok": 4}
    for r in sorted(rows, key=lambda r: (order[r[2]], r[0])):
        print("| " + " | ".join(r) + " |")
    counts = {s: sum(1 for r in rows if r[2] == s) for s in order}
    print("\n" + ", ".join(f"{k}={v}" for k, v in counts.items() if v))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
