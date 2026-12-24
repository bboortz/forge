---
paths:
  - "images/**"
  - "scripts/build-image.sh"
  - "scripts/smoke-server.sh"
---

Read `memory/docker-standard.md` before editing an image. For a `FROM scratch` runtime, also read
`memory/scratch-closures.md`: missing closure files only show up at run time. When adding an image or changing
its base or tier, also read `memory/design-decisions.md`.
