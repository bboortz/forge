# Forge — top-level Makefile. See memory/workflow.md for the gate matrix.
#
# Primary variables (override via `make <target> VAR=value`):
#   IMAGE_DIR  ?= python-slim-trixie    (directory under images/)
#   REGISTRY   ?= forge-local           (CI overrides to ghcr.io/bboortz)
#
# Repo + tag are resolved from images/<IMAGE_DIR>/image.yaml so callers only
# ever pass IMAGE_DIR. test-images delegates to scripts/test-images.sh which
# does its own yaml resolution.

IMAGE_DIR ?= pre-builder/python-slim-trixie
REGISTRY  ?= forge-local
OUT_DIR   ?= build

# Resolve repo + tag from the image's yaml (only when the dir exists; empty
# otherwise so `make help` etc. stay usable). `repo:` is optional — defaults
# to the image dir name per FG-004. Quoted tag values (e.g. `tag: "3.13"`)
# are stripped by the awk to yield a clean `3.13`.
_IMAGE_YAML := images/$(IMAGE_DIR)/image.yaml
_REPO_EXPLICIT := $(if $(wildcard $(_IMAGE_YAML)),$(shell awk '/^repo:/ {gsub(/["\x27]/,"",$$2); print $$2; exit}' $(_IMAGE_YAML)))
_REPO := $(or $(_REPO_EXPLICIT),$(IMAGE_DIR))
_TAG  := $(if $(wildcard $(_IMAGE_YAML)),$(shell awk '/^tag:/ {gsub(/["\x27]/,"",$$2); print $$2; exit}' $(_IMAGE_YAML)))
IMAGE := $(REGISTRY)/$(_REPO):$(_TAG)
# FG-070: _REPO may contain `/` for nested dirs (pre-builder/, base/, mirror/).
# IMAGE_SLUG is used as a flat filename component so slashes must be replaced.
IMAGE_SLUG := $(subst /,_,$(_REPO))-$(_TAG)

SBOM  := $(OUT_DIR)/$(IMAGE_SLUG).sbom.json
GRYPE := $(OUT_DIR)/$(IMAGE_SLUG).grype.json

COSIGN_DIR := .cosign
COSIGN_KEY := $(COSIGN_DIR)/cosign.key
COSIGN_PUB := $(COSIGN_DIR)/cosign.pub

LOCAL_REGISTRY_PORT ?= 5555
LOCAL_REGISTRY_NAME := forge-local-registry
LOCAL_IMAGE         := localhost:$(LOCAL_REGISTRY_PORT)/$(_REPO):$(_TAG)

# SHARD splits test-acceptance + test-images for ci-nightly (#265): `paperclip`
# = the tests that build a paperclip image + those images' smokes, `rest` =
# everything else, empty = all. Both halves are derived from one list, so a new
# test always lands in exactly one shard (FG-038 checks this).
SHARD ?=
ifneq ($(filter-out paperclip rest,$(SHARD)),)
$(error SHARD must be empty, 'paperclip' or 'rest', got '$(SHARD)')
endif
_ALL_ACCEPTANCE  := $(wildcard tests/acceptance/test_FG_*.sh)
# By name too: a test can build the image through a variable, and grep misses that.
_PAPERCLIP_TESTS  = $(sort $(wildcard tests/acceptance/test_FG_*paperclip*.sh) \
                      $(shell grep -lE 'build-image\.sh paperclip-' $(_ALL_ACCEPTANCE)))
ifeq ($(SHARD),paperclip)
ACCEPTANCE_TESTS := $(filter $(_PAPERCLIP_TESTS),$(_ALL_ACCEPTANCE))
else ifeq ($(SHARD),rest)
ACCEPTANCE_TESTS := $(filter-out $(_PAPERCLIP_TESTS),$(_ALL_ACCEPTANCE))
else
ACCEPTANCE_TESTS := $(_ALL_ACCEPTANCE)
endif

.PHONY: help tools install-hooks lint build scan sign-local verify \
        test-images test-acceptance list-acceptance test-fast check check-strict \
        check-smart check-smart-strict check-docs \
        hook-commit hook-push secret-scan-staged \
        scan-regression scan-baseline-update check-versions scan-published \
        verify-sid-pins verify-traceability verify-contracts verify-image-dirs verify-no-upstream-drift verify-index-status verify-changelog release-prep verify-no-stale-cosign-identity verify-no-pipe-to-shell verify-claude-context clean-local-images \
        _local-registry _local-registry-stop

help:
	@echo "Forge targets:"
	@echo "  tools                install cosign/grype/syft to ~/.local/bin if missing (needs docker)"
	@echo "  install-hooks        register pre-commit + pre-push git hooks locally"
	@echo "  lint                 hadolint / shellcheck / yamllint / actionlint"
	@echo "  verify-sid-pins      enforce CVE + removal condition + date per pin"
	@echo "  verify-traceability  enforce story ↔ plan ↔ test ↔ CAP links"
	@echo "  verify-contracts     enforce image PROMISES ↔ EXPECTATIONS graph (FG-010)"
	@echo "  verify-image-dirs    enforce source + local Dockerfile mutual exclusion (FG-012)"
	@echo "  verify-no-upstream-drift  (FG-042) catch Dockerfiles bypassing forge pre-builders"
	@echo "  verify-changelog     (FG-097) CHANGELOG.md documents current VERSION (fleet SH-063)"
	@echo "  release-prep BUMP=patch|minor|major  (FG-105) next VERSION from latest tag + stamp CHANGELOG [Unreleased]"
	@echo "  build                scripts/build-image.sh \$$IMAGE_DIR"
	@echo "  scan                 syft SBOM + grype scan → $(OUT_DIR)/"
	@echo "  sign-local           push $(IMAGE) to localhost:$(LOCAL_REGISTRY_PORT) and cosign-sign"
	@echo "  verify               cosign verify (local key)"
	@echo "  test-images          scripts/test-images.sh (all images)"
	@echo "  test-acceptance      bash tests/acceptance/test_FG_*.sh"
	@echo "  test-fast            lint + verify-sid-pins + verify-traceability + verify-contracts + verify-docs-structure + verify-no-stale-cosign-identity + verify-no-pipe-to-shell + verify-claude-context"
	@echo "  check                test-fast + test-acceptance + test-images"
	@echo "  check-strict         clean-local-images + check (nightly / release gate); SHARD=paperclip|rest runs one half"
	@echo "  check-smart          FG-017: scope-aware gate (test-fast + affected images only)"
	@echo "  check-smart-strict   check-smart with per-image wipe (pre-push gate)"
	@echo "  scan-regression      FG-019: new-CRITICAL diff for \$$IMAGE_DIR vs baseline"
	@echo "  scan-baseline-update FG-019: regenerate scan-baseline.json for \$$IMAGE_DIR"
	@echo "  check-versions       FG-104: pins vs upstream latest + advisories (network)"
	@echo "  scan-published       FG-104: scan-regression against every published GHCR image"
	@echo "  clean-local-images   docker rmi every forge-local/* image"
	@echo ""
	@echo "Variables: IMAGE_DIR=$(IMAGE_DIR) REGISTRY=$(REGISTRY)"
	@echo "Resolved:  IMAGE=$(IMAGE)"

# FG-108: same images as CI (build.yml), extracted with docker — no remote
# install scripts. Tools already on PATH are left alone.
tools:
	@mkdir -p $$HOME/.local/bin
	@command -v syft   >/dev/null || bash scripts/install-tool-from-docker.sh anchore/syft:latest  /syft  $$HOME/.local/bin/syft
	@command -v grype  >/dev/null || bash scripts/install-tool-from-docker.sh anchore/grype:latest /grype $$HOME/.local/bin/grype
	@command -v cosign >/dev/null || bash scripts/install-tool-from-docker.sh gcr.io/projectsigstore/cosign:v2.6.6 /ko-app/cosign $$HOME/.local/bin/cosign
	@command -v pre-commit >/dev/null || { echo "  pre-commit missing — install with: pipx install pre-commit"; false; }
	@for t in hadolint shellcheck yamllint actionlint jq gitleaks; do \
	  command -v $$t >/dev/null || echo "  $$t missing (install via your package manager)"; \
	done

install-hooks:
	@command -v pre-commit >/dev/null || { echo "pre-commit missing — install with: pipx install pre-commit"; exit 1; }
	pre-commit install
	pre-commit install --hook-type pre-push

lint:
	@# FG-017 C: lint inputs resolved via `git ls-files` so pre-push sees
	@# exactly what CI sees after push. Protects against the "untracked
	@# working-tree file masks a CI failure" class of bug (homelab lesson).
	@# Each external linter is guarded with `command -v` so `make lint` stays
	@# usable on any environment (dev workstation, ci-patch runner without
	@# full lint-tool installs, etc.). ci-branch installs the full set and
	@# remains the authoritative lint gate (mirrors homelab SH-054 pattern).
	@if command -v hadolint >/dev/null 2>&1; then echo "→ hadolint"; git ls-files 'images/*/Dockerfile' | xargs -r hadolint; else echo "  hadolint missing — skipping"; fi
	@# scripts/secret-scan.sh is an unchanged copy from shepherd, which lints it (SH-075).
	@if command -v shellcheck >/dev/null 2>&1; then echo "→ shellcheck"; git ls-files 'tests/acceptance/*.sh' 'images/*/tests/*.sh' 'scripts/*.sh' ':!scripts/secret-scan.sh' | xargs -r shellcheck; else echo "  shellcheck missing — skipping"; fi
	@if command -v yamllint >/dev/null 2>&1; then echo "→ yamllint"; git ls-files '.github/*.yaml' '.github/**/*.yaml' '.github/*.yml' '.github/**/*.yml' 'images/*/image.yaml' 'images/*/PROMISES.yaml' 'images/*/EXPECTATIONS.yaml' \
	  | xargs -r yamllint -d "{extends: default, rules: {line-length: disable, document-start: disable, truthy: {check-keys: false}}}"; else echo "  yamllint missing — skipping"; fi
	@if command -v actionlint >/dev/null; then echo "→ actionlint"; git ls-files '.github/workflows/*.yml' | xargs -r actionlint; else echo "  actionlint missing — skipping"; fi
	@echo "→ exec-bit check"
	@# FG-017 C: every git-tracked .sh must be +x so shellcheck doesn't silently skip it.
	@failed=0; for f in $$(git ls-files '*.sh'); do \
	  if [ ! -x "$$f" ]; then echo "  ✗ $$f missing exec bit (chmod +x it)" >&2; failed=1; fi; \
	done; [ "$$failed" -eq 0 ]

# SH-065 — fleet-standard staged secret scan, the commit-tier analogue of
# check-docs membership on push. Distinct from the full-repo `secret-scan`
# (manual/nightly, grows with the history): bounded to the staged
# diff so it fits the budget. Fails closed if gitleaks is absent.
secret-scan-staged:
	@scripts/secret-scan.sh staged

.PHONY: secret-scan
# secret-scan (SH-075): gitleaks scan of the full history, for the nightly.
secret-scan:
	@scripts/secret-scan.sh full

verify-sid-pins:
	@bash scripts/verify-sid-pins.sh

verify-traceability:
	@bash scripts/verify-traceability.sh

verify-contracts:
	@python3 scripts/verify-contracts.py

verify-image-dirs:
	@bash scripts/verify-image-dirs.sh

# FG-068: two-way check that every Dockerfile / image.yaml source URL has an
# inventory entry in scripts/_upstream_sources.py AND every inventory entry
# is referenced by at least one declared consumer.
verify-source-inventory:
	@python3 scripts/verify-source-inventory.py

# FG-042 follow-up: catch any new Dockerfile that FROMs python:3.14-slim-trixie
# or debian:trixie-slim directly instead of going through the forge-rooted
# pre-builders (python-slim-trixie / debian-slim-trixie). Pre-commit guard;
# ci-branch.yml's acceptance-test §7 is the complementary CI guard.
verify-no-upstream-drift:
	@bash scripts/verify-no-upstream-drift.sh

# FG-064: every images/*/Dockerfile follows a parser-friendly convention
# (allowlisted ARG *_REF=, named stages, resolvable COPY --from=, no
# intra-layer FROM edges) so scripts/image_from_graph.py can derive the
# dep graph with zero drift.
verify-dockerfile-conformance:
	@python3 scripts/verify-dockerfile-conformance.py

# FG-083: every images/*/tests/smoke_*.sh must be referenced by a
# PROMISES.yaml `tests:` entry. Catches test→promise orphans.
verify-no-orphan-smokes:
	@python3 scripts/verify-no-orphan-smokes.py

# FG-083: if a PROMISES.yaml's promise count changed vs base branch,
# its `version:` field must also differ. Git-diff aware. Base defaults
# to origin/dev; override via GIT_DIFF_BASE or GITHUB_BASE_REF (PR CI).
verify-promises-version-bump:
	@bash scripts/verify-promises-version-bump.sh

# FG-086: enforce the docs/ three-folder structure. docs/ top-level contains
# only {specs, plan, stories}/; each subdir has a known allowed file set; no
# active (non-historical) file references pre-FG-086 doc paths.
verify-docs-structure:
	@bash scripts/verify-docs-structure.sh

# FG-093 / SH-056: catch docs/stories/INDEX.md ↔ story frontmatter status
# drift. Byte-identical to shepherd's scripts/verify-index-status.sh (fleet
# convention). Wired below as a fourth sibling of check-docs.
verify-index-status:
	@scripts/verify-index-status.sh

# FG-097 / SH-063: fleet-canonical CHANGELOG.md presence/freshness gate.
# PASS when the current VERSION is documented: either a stamped heading
# `## [v<VERSION>]` / `## [<VERSION>]`, OR a non-empty `## [Unreleased]`
# section. Byte-identical to shepherd's scripts/verify-changelog.sh (fleet
# convention). Wired below as a fifth sibling of check-docs. Bypass via
# SKIP_CHANGELOG=1 (emergencies only).
verify-changelog:
	@sh scripts/verify-changelog.sh

# FG-105: prepare a release on a chore/release-prep-X.Y.Z branch. Derives the
# next version from the highest v* tag (not ./VERSION), stamps CHANGELOG.md's
# [Unreleased] body as `## [vX.Y.Z] - <today UTC>` (fails if there is nothing
# to release), then writes VERSION. ci-release's preflight refuses to tag
# until this diff is merged and [Unreleased] is still empty.
release-prep:
	@test -n "$(BUMP)" || { echo "usage: make release-prep BUMP=patch|minor|major" >&2; exit 2; }
	@git fetch -q --tags origin 2>/dev/null || true
	@v=$$(python3 scripts/changelog-stamp.py next-version --bump "$(BUMP)") && \
	  python3 scripts/changelog-stamp.py stamp --version "$$v" && \
	  printf '%s\n' "$$v" > VERSION && \
	  echo "✓ VERSION=$$v; open a chore/release-prep-$$v PR to dev, then dispatch ci-release once it is green"

# FG-094: commit-time grep gate against the pre-FG-094 exact-branch
# cosign-identity string. Scheduled workflows sign with the default
# branch's ref; SH-029 flipped default to dev; the documented verify
# command moved to --certificate-identity-regexp. This gate stops the
# legacy string from re-entering the tree.
verify-no-stale-cosign-identity:
	@bash scripts/verify-no-stale-cosign-identity.sh

# FG-108: no file may download a script and feed it straight to a shell.
verify-no-pipe-to-shell:
	@python3 scripts/verify-no-pipe-to-shell.py

# FG-109: CLAUDE.md + imports stay within the launch budget, and every other
# memory/ file is reachable through CLAUDE.md and a .claude/rules/ pointer.
verify-claude-context:
	@python3 scripts/verify-claude-context.py

# ---------------------------------------------------------------------------
# FG-092 / SH-055 — fleet-wide `check-docs` wrapper. Each fleet repo exposes
# a `check-docs` target under the SAME NAME but with a repo-specific body.
# Forge wraps the three doc/metadata-drift gates that catch the staleness
# classes observed during the SH-042/044/052/054 push. Delegates only —
# no new logic. See docs/plan/FG-092-check-docs-plan.md for the fleet map.
# FG-093 / SH-056 appends verify-index-status as a fourth sibling delegate.
# FG-097 / SH-063 appends verify-changelog as a fifth sibling delegate.
# ---------------------------------------------------------------------------
check-docs: verify-traceability verify-sid-pins verify-promises-version-bump verify-index-status verify-changelog

# FG-064: regenerate the mermaid dep graph in docs/specs/image-dependency-graph.md
# between the GENERATED markers + the SVG alongside it. Narrative sections
# outside the markers are preserved verbatim.
dep-graph: dep-graph-md dep-graph-svg

dep-graph-md:
	@python3 scripts/image_from_graph.py --emit=mermaid --write docs/specs/image-dependency-graph.md

# FG-064: Docker-based mermaid-cli renders the SVG that GitHub mobile +
# external consumers see. No-op if Docker is unavailable (CI always has it;
# the drift gate still catches staleness server-side).
dep-graph-svg:
	@bash scripts/mermaid-to-svg.sh

# FG-064: drift gate — regenerate, then assert no diff on BOTH the markdown
# and the SVG. Wired into test-fast so CI catches stale graphs on every PR.
verify-dep-graph-fresh: dep-graph
	@git diff --exit-code docs/specs/image-dependency-graph.md docs/specs/image-dependency-graph.svg \
	  || { echo "✗ docs/specs/image-dependency-graph.{md,svg} is out of date — run \`make dep-graph\` and commit the result"; exit 1; }

# FG-019: scan-regression gate. Diffs grype CRITICAL findings for IMAGE_DIR
# vs the committed images/$(IMAGE_DIR)/scan-baseline.json, subtracting any
# waivers listed in PROMISES.yaml's absence.os-cves entry. Also invoked
# per-image by scripts/smart-check.sh's scoped loop.
scan-regression:
	@python3 scripts/scan-regression.py "$(IMAGE_DIR)"

# FG-104: weekly version audit (also run by .github/workflows/version-audit.yml).
# check-versions — hand-maintained pins vs upstream + OSV/GitHub advisories.
# scan-published — scan-regression gate against every published GHCR digest.
# Runbook: docs/specs/version-audit.md
check-versions:
	@python3 scripts/check-upstream-versions.py

scan-published:
	@bash scripts/scan-published.sh

# FG-019: regenerate the baseline from the current build's grype scan.
# Devs run this when intentionally accepting a baseline change.
scan-baseline-update: build
	@python3 scripts/scan-baseline-update.py "$(IMAGE_DIR)"

build:
	@bash scripts/build-image.sh "$(IMAGE_DIR)"

scan: build
	@mkdir -p $(OUT_DIR)
	@echo "→ syft $(IMAGE) → $(SBOM)"
	@syft "$(IMAGE)" -o cyclonedx-json="$(SBOM)"
	@echo "→ grype $(IMAGE) → $(GRYPE)"
	@grype "$(IMAGE)" -o json > "$(GRYPE)" || true

_local-registry:
	@docker container inspect $(LOCAL_REGISTRY_NAME) >/dev/null 2>&1 || \
	  docker run -d --rm --name $(LOCAL_REGISTRY_NAME) -p $(LOCAL_REGISTRY_PORT):5000 registry:2 >/dev/null

_local-registry-stop:
	@docker rm -f $(LOCAL_REGISTRY_NAME) >/dev/null 2>&1 || true

$(COSIGN_KEY):
	@mkdir -p $(COSIGN_DIR)
	@echo "→ generating local cosign key pair under $(COSIGN_DIR)/"
	@cd $(COSIGN_DIR) && COSIGN_PASSWORD="" cosign generate-key-pair

sign-local: build _local-registry $(COSIGN_KEY)
	@docker tag $(IMAGE) $(LOCAL_IMAGE)
	@docker push $(LOCAL_IMAGE) >/dev/null
	@echo "→ cosign sign $(LOCAL_IMAGE)"
	@COSIGN_PASSWORD="" cosign sign --yes --key $(COSIGN_KEY) --tlog-upload=false --allow-insecure-registry $(LOCAL_IMAGE) >/dev/null

verify: $(COSIGN_PUB) _local-registry
	@echo "→ cosign verify $(LOCAL_IMAGE)"
	@COSIGN_PASSWORD="" cosign verify --key $(COSIGN_PUB) --insecure-ignore-tlog --allow-insecure-registry $(LOCAL_IMAGE) >/dev/null

test-acceptance:
	@for t in $(ACCEPTANCE_TESTS); do \
	  echo "→ $$t"; \
	  env -u SHARD _FORGE_IN_CHECK=1 bash $$t || exit 1; \
	done

list-acceptance:
	@printf '%s\n' $(ACCEPTANCE_TESTS)

test-images:
	@bash scripts/test-images.sh $(if $(SHARD),--shard $(SHARD))

test-fast: lint verify-sid-pins verify-traceability verify-contracts verify-image-dirs verify-source-inventory verify-no-upstream-drift verify-dockerfile-conformance verify-no-orphan-smokes verify-promises-version-bump verify-docs-structure verify-no-stale-cosign-identity verify-no-pipe-to-shell verify-claude-context verify-dep-graph-fresh

check: test-fast test-acceptance test-images

# check-strict wipes forge-local/* before running make check so stale image
# references in tests can't hide behind a workstation-cached image. Used by
# nightly cron + release workflow. Pre-push uses check-smart-strict (FG-017).
clean-local-images:
	@bash scripts/clean-local-images.sh

# FG-023: wipe stamp-skip cache so check-strict is truly cold.
clean-stamps:
	@rm -rf .make/stamps/ && echo "clean-stamps: wiped .make/stamps/"

check-strict: clean-local-images clean-stamps check

# FG-017: scope-aware gate. Runs test-fast (full-repo lint) + builds + smokes
# + acceptance only for images affected by the current diff vs origin/dev.
# Bails out to check-strict on structural changes (scripts/, scratch-base,
# >4 images). See scripts/smart-check.sh.
check-smart:
	@bash scripts/smart-check.sh

# check-smart with per-affected-image docker wipe. Used by pre-push hook;
# nightly cron still runs check-strict from cold as the safety net.
check-smart-strict:
	@bash scripts/smart-check.sh

# ---------------------------------------------------------------------------
# SH-042 / SH-064 / SH-065 — fleet-wide hook-commit / hook-push tier wrappers.
# Each tier name means the same thing on every fleet repo; step contents stay
# repo-native. COMMIT_STEPS is fast/static/staged-only (lint + the mandatory
# secret-scan-staged token); the whole-repo verify-* doc chains
# (verify-sid-pins, verify-traceability) moved to push (via check-docs) —
# commit budget ~15 s. PUSH_STEPS is lint + check-docs; the heavy scope-aware
# acceptance tier (check-smart-strict, FG-017) moved to ci-branch (BRANCH_STEPS)
# since it can take minutes and depends on Docker/registry access, over the
# push-tier budget. See shepherd docs/plan/HANDOFF-hook-tier-content-alignment.md
# for the fleet contract; forge-side story is FG-091.
# ---------------------------------------------------------------------------
COMMIT_STEPS ?= lint secret-scan-staged
PUSH_STEPS   ?= lint check-docs

hook-commit: $(COMMIT_STEPS)
hook-push:   $(PUSH_STEPS)

##@ Shepherd dev-cycle contract (SH-014 / SH-019)
#
# Spec: https://github.com/bboortz/shepherd/blob/main/docs/specs/dev-cycle-contract.md
#
# Forge was flagged in the dev-cycle doc as having an "early start" for
# affected-only: scripts/affected_images.py + scripts/smart-check.sh. This
# PR wires that native idiom into the shepherd contract.
#
# Dev-cycle-doc prescription for forge:
# - `make test` (alias of `test-fast`) — currently missing.
# - `test-affected` uses `scripts/smart-check.sh`.

.PHONY: test test-affected smoke release-artifacts \
        ci-branch ci-patch ci-release ci-nightly ci-nightly-body

# Dev-cycle-doc prescription: `make test` alias of `test-fast`. Was missing.
test: test-fast

# Contract entry points — anchor on forge's native idioms.
test-affected:
	@bash scripts/smart-check.sh   # FG-017 scoped run: affected images only
# `smoke` = test-fast (fast lint + verify-* without image builds).
smoke: test-fast
# `release-artifacts` — forge's build target builds images. ci-release will
# promote-by-digest in a later SH (SH-022 scope extension).
release-artifacts: build

# Tier bodies. (FG-092 / SH-055 wires check-docs into ci-branch so CI
# backs up pre-push's doc-staleness gate.)
ci-branch:  lint check-docs test-affected check-smart-strict    # PR gate: lint + docs-drift + affected-only scoped run + scope-aware strict acceptance tier (SH-064/065: moved here from pre-push)
ci-patch:   smoke                             # post-merge smoke (fast; no rebuild)

# ci-release-promote + ci-release: dev → main promotion.
#
# The actual promotion lives in .github/workflows/ci-release.yml, which
# opens a dev → main PR, auto-merges on green checks, and tags v<VERSION>
# on the resulting main HEAD. This PR path is required because main's
# classic branch protection mandates the `resolve-pr` status check
# (shepherd-gates app 15368) which never fires on direct pushes — see
# the workflow file header for the full 2026-11-28 retro.
#
# These Makefile aliases exist so a developer who types `make ci-release`
# out of habit gets dispatched to the workflow instead of a stale direct-
# push recipe. Requires gh CLI + auth.
.PHONY: ci-release-promote
ci-release-promote: ci-release

ci-release:
	@command -v gh >/dev/null || { echo "gh CLI required (https://cli.github.com)"; exit 1; }
	@echo "→ dispatching ci-release.yml on dev"
	@gh workflow run ci-release.yml --ref dev
	@echo "→ tail run: gh run watch \$$(gh run list --workflow=ci-release.yml --limit 1 --json databaseId --jq '.[0].databaseId')"

ci-nightly: ci-nightly-body
ci-nightly-body: check-strict      # nightly: full 83-test matrix from cold
