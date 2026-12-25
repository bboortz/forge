# FG-110 — Plan: Ergo IRC server on scratch

**Story**: [`docs/stories/FG-110-ergo-scratch-trixie.md`](../stories/FG-110-ergo-scratch-trixie.md)
**Status**: shipped
**Branch**: `feat/FG-110-ergo-scratch-trixie`

## Design delta

**From source on `builder/go-trixie`, runtime `FROM scratch`.** Same shape as node-exporter. Ergo is pure Go (its SQLite driver too), so `CGO_ENABLED=0` with upstream's release tags (`i18n mysql postgresql sqlite`) gives a static binary. The source tree vendors its dependencies, so compiling needs no network.

**Version pinned (`v2.19.1` → tag `2.19`), not latest at build time.** Ergo upgrades the `ircd.db` schema with `autoupgrade`, and going back to an older image afterwards fails. A daily rebuild must not do that unannounced. `check-upstream-versions.py` tracks the pin; the daily rebuild still brings Go stdlib fixes.

**Upstream's paths.** `/ircd-bin/{ergo,default.yaml,languages}`, workdir and volume `/ircd`. Homelab's entrypoint, config and data work as they are.

**No `run.sh`, no baked config.** `run.sh` needs a shell. Baking `default.yaml` as the active config would start a server nobody configured, with upstream's placeholder operator entry. The image ships it as a template and exits when `/ircd/ircd.yaml` is missing.

**uid 65532 by default.** Upstream runs as root. Homelab overrides the uid with 10084, so the smokes run under a foreign uid too.

**`HEALTHCHECK` is `/hc tcp://127.0.0.1:6667`.** Needs a plaintext loopback listener, which both `default.yaml` and homelab's config have (homelab makes the port configurable; its default is 6667).

**SBOM from the compiled binary**, as in prometheus-scratch-trixie. It lists what ships, including the Go stdlib.

## Alternatives rejected

- **`mirror/ergo`** (signed passthrough of upstream's image): keeps Alpine, the shell and root, and is only as fresh as the last Ergo release.
- **Slim variant with a shell for `run.sh`**: only the first-start config generation needs it, and homelab bypasses `run.sh` already.
- **Latest release at build time (FG-050)**: see the schema point above.
- **Overriding `golang.org/x/text`** to clear the findings below: Forge waits for upstream on vendored dependencies (IDEAS.md, 2026-12-18 entry).

## Known findings

Measured 2026-12-25 on v2.19.1, the newest release.

- **In the binary: 0 Critical, 2 High**, both in the vendored `golang.org/x/text` v0.32.0: GO-2026-5970 (infinite loop in `unicode/norm`, fixed in 0.39.0) and GO-2026-6629 (panic in `secure/precis`, fixed in 0.41.0). Ergo imports both packages. Whether a client can trigger them was not analysed. Upstream's own image has the same two, plus a Critical and further findings in its older Go stdlib that this build doesn't have. Tracked in IDEAS.md.
- **In the SBOM only: 7 Criticals in `golang.org/x/crypto` v0.46.0, accepted in `scan-baseline.json`.** The scan gate reads `/sbom.json`, which names modules, not packages. All seven affect `x/crypto/ssh` and its subpackages. Ergo's vendor tree doesn't contain them, so they can't be compiled in, and grype reports none of them when it scans the binary. The Dockerfile fails the build if a later release vendors `x/crypto/ssh`, so the acceptance can't outlive its reason.

## Breaking changes

None; new image. For someone moving from upstream's image:

- supply `/ircd/ircd.yaml` yourself;
- `/ircd` must be writable by uid 65532, or set `user:`;
- replace `nc -z` health checks with `/hc tcp://127.0.0.1:6667`.

## Merge plan

Standard gates (`memory/workflow.md § Blocking gates`). None waived.

## Rollout plan

1. PR to `dev`, then the next release promotes it to `main`; the daily build publishes `:2.19` and `:latest`.
2. New GHCR packages can start private: check that an anonymous pull works.
3. Homelab PR: set `irc_ergo_image: ghcr.io/bboortz/ergo-scratch-trixie:2.19`, switch the health check to `/hc`, and add the image to the role's cosign verification. Homelab's `genpasswd` recipe works unchanged.

## Shipping evidence

`test` = `tests/acceptance/test_FG_110_ergo-scratch-trixie.sh`; smokes are in `images/ergo-scratch-trixie/tests/` and run by test § 4.

| Item | Pointer | Status |
|------|---------|--------|
| Scenario: the release is pinned and tracked | test § 2 | ✅ |
| Scenario: the image keeps upstream's layout without a shell | `smoke_contents.sh`, `smoke_no_shell.sh` | ✅ |
| Scenario: clients chat behind a server password | `smoke_chat_roundtrip.sh` | ✅ |
| Scenario: accounts survive an image update | `smoke_accounts_persist.sh` | ✅ |
| Scenario: certificate renewal keeps clients connected | `smoke_tls_rehash.sh` | ✅ |
| Scenario: Docker reports health | `smoke_hc_healthcheck.sh` | ✅ |
| CAP `image.ergo-serves-irc` | test § 4 + `docs/specs/CAPABILITIES.md#imageergo-serves-irc` | ✅ |
| CAP `build.from-go-source` (EXT) | test § 3 | ✅ |
| CAP `image.hc-embedded` (EXT) | `smoke_hc_healthcheck.sh` | ✅ |
| Homelab's config template works | by hand 2026-12-25: `ircd.yaml.j2` rendered with test values, host networking, foreign uid, `/certs` mounted read-only; two clients chatted, `/hc` passed | ✅ |
| Build/scan/verify symmetry | Built and scanned in test §§ 3 and 5; signing and verification come from the shared publish workflow | ✅ |
| Accepted Criticals are not in the image | Dockerfile guard on `vendor/golang.org/x/crypto/ssh`; image scan reports 0 Critical | ✅ |
| Self-consistency | Outbound TLS is covered by the CA bundle and `SSL_CERT_FILE` check only: Ergo has no command that makes an HTTPS request, so there is no real-HTTPS smoke (as with alertmanager) | ✅ |
