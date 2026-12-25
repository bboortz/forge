---
paths:
  - ".github/workflows/**"
  - "Makefile"
  - "docs/specs/version-audit.md"
  - "images/**/PROMISES.yaml"
  - "images/**/scan-baseline.json"
  - "images/**/sid-pins/**"
  - "scripts/*cosign*"
  - "scripts/check-upstream-versions.py"
  - "scripts/install-tool-from-docker.sh"
  - "scripts/scan-*"
  - "scripts/verify-published.sh"
  - "scripts/verify-sid-pins.sh"
---

Read `memory/supply-chain.md` before changing how images are scanned, signed or verified, or accepting a CVE in a
baseline or waiver: it holds the scan/SBOM/sign/verify order, the CVE triage rules and the cosign pin review date.
