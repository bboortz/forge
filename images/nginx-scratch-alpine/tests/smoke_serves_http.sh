#!/usr/bin/env bash
# Smoke: nginx listens on :80 and responds. Accepts HTTP 200 OR 404 — Alpine's
# nginx package ships a default server block that returns 404 for all paths
# by design ("prevents chance access to any other virtualhost"). The smoke
# verifies "nginx is responding" (answered TCP + served some HTTP status).
# FG-103: the ready probe must demand a REAL status (1xx-5xx). curl prints
# `000` on connection-refused, which the earlier `^[0-9]{3}` accepted — the
# probe went "ready" before nginx listened and the test raced it (ci-nightly
# 2026-12-06: failed in 0.2s with empty container logs).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

: "${IMAGE_NAME:=nginx-scratch-alpine}"
: "${IMAGE_TAG:=latest}"
: "${REGISTRY:=forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"

exec bash scripts/smoke-server.sh \
  --image "${IMAGE}" \
  --port 80 \
  --ready "curl -s --max-time 2 -o /dev/null -w '%{http_code}' http://127.0.0.1:__HOST_PORT__/ | grep -qE '^[1-5][0-9]{2}$'" \
  --test  "curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:__HOST_PORT__/ | grep -qE '^(200|404)'" \
  --timeout 20
