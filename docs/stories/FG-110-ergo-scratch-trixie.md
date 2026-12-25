---
id: FG-110
slug: ergo-scratch-trixie
status: shipped         # draft → ready → in-progress → shipped
owner: bboortz
created: 2026-12-25
---

# FG-110 — Ergo IRC server on scratch

Homelab runs the Ergo IRC server from `ghcr.io/ergochat/ergo:v2.19.1` on two hosts (HL-084). That image is an Alpine build with a shell, runs as root by default, isn't rebuilt between Ergo releases, and is one of the few homelab containers outside Forge's scan, SBOM and signature chain. This story adds `ghcr.io/bboortz/ergo-scratch-trixie:2.19`, built from the same upstream release and usable with homelab's existing config and data.

## 9 canonical answers

1. **Who** — Homelab operator running `irc-ergo` on server2 and hetzner-staging; Forge maintainer who bumps the version.
2. **When** — A Go stdlib fix lands between Ergo releases (the daily rebuild picks it up); a new Ergo release appears (the weekly version audit reports it); homelab deploys the `irc` role.
3. **What success looks like** — The image serves IRC with homelab's `ircd.yaml` and `/ircd` data unchanged, has no shell and no Debian CVEs, and passes `cosign verify` like every Forge image.
4. **Urgency** — Quality of life. The upstream image works today.
5. **Happy path** — Operator writes `/ircd/ircd.yaml` (starting from `defaultconfig`, with a hash from `genpasswd`) → starts the container → clients connect over TLS on 6697 → a renewed certificate is loaded with SIGHUP.
6. **Edge cases / failure modes** —
   - No config mounted: Ergo exits with an error. Upstream's `run.sh` generated a config on first start; that needs a shell.
   - The container runs under another uid (homelab: 10084) with a bind-mounted `/ircd`.
   - Health checks that call `nc` fail, because the image has none. `/hc tcp://…` replaces it.
   - An Ergo upgrade can change the `ircd.db` schema, and an older image can't read the result. The version is therefore pinned.
7. **Out of scope** — The homelab change itself (separate PR there); irc-logger; generating a config on first start; MySQL/PostgreSQL history tests; arm64.
8. **How we know it's done** — see Gherkin below.
9. **Capabilities delivered or extended** —

   - NEW `image.ergo-serves-irc` — Ergo on scratch, compatible with upstream's paths and data
   - EXT `build.from-go-source` — one more consumer of `builder/go-trixie`
   - EXT `image.hc-embedded` — `/hc` with a TCP probe for a non-HTTP service

## Gherkin acceptance

```
Scenario: the release is pinned and tracked
  Given ERGO_VERSION in the Dockerfile is an exact release
  When the weekly version audit lists its pins
  Then ergo is listed with that version
   And the image tag is its major.minor

Scenario: the image keeps upstream's layout without a shell
  Given a built ergo-scratch-trixie
  When its filesystem is inspected
  Then /ircd-bin/{ergo,default.yaml,languages} and /ircd exist
   And there is no shell and no active /ircd/ircd.yaml

Scenario: clients chat behind a server password
  Given Ergo runs under an arbitrary uid with a bind-mounted /ircd
  When two clients send the server password and join a channel
  Then a message from one reaches the other
   And a client with a wrong password is refused

Scenario: accounts survive an image update
  Given an account registered through NickServ
  When the container is stopped and replaced
  Then SASL login with that account succeeds

Scenario: certificate renewal keeps clients connected
  Given a client connected over TLS on 6697
  When the certificate files change and the container gets SIGHUP
  Then new connections see the new certificate
   And the existing client is still connected

Scenario: Docker reports health
  Given a config with a plaintext listener on port 6667
  When the container has started
  Then its health status becomes healthy
```

## References

- Plan: `docs/plan/FG-110-ergo-scratch-trixie-plan.md`
- Red test: `tests/acceptance/test_FG_110_ergo-scratch-trixie.sh`
- Capabilities: see `docs/specs/CAPABILITIES.md`
- Upstream: `github.com/ergochat/ergo`; homelab: `docs/stories/HL-084-irc-server.md`
