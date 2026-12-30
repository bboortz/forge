#!/usr/bin/env bash
# Smoke — the MongoDB monitor type works with the replaced driver (#267).
# Upstream pins mongodb ~4.17.2 (CVE-2026-126837); the Dockerfile installs a
# fixed 7.x. This runs Uptime Kuma's own monitor code against a real server.
set -euo pipefail

IMAGE_NAME="${IMAGE_NAME:-uptime-kuma-slim-trixie}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
REGISTRY="${REGISTRY:-forge-local}"
IMAGE="${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"
# Google's Docker Hub mirror: no anonymous pull limit on shared CI runners.
MONGO_IMAGE="${MONGO_IMAGE:-mirror.gcr.io/library/mongo:8.0}"

ver="$(docker run --rm --entrypoint=node "${IMAGE}" -p 'require("/app/node_modules/mongodb/package.json").version')"
[[ "$(printf '%s\n' 7.8.0 "${ver}" | sort -V | head -1)" == "7.8.0" ]] \
  || { echo "  ✗ mongodb driver ${ver} < 7.8.0 (CVE-2026-126837)" >&2; exit 1; }
echo "  ✓ mongodb driver ${ver} >= 7.8.0"

NET="smoke-kuma-mongo-$$"
trap 'docker rm -f "${NET}" >/dev/null 2>&1 || true; docker network rm "${NET}" >/dev/null 2>&1 || true' EXIT
docker network create "${NET}" >/dev/null
docker run -d --name "${NET}" --network "${NET}" --network-alias mongo "${MONGO_IMAGE}" >/dev/null

# The driver itself waits up to 30 s for the server (serverSelectionTimeoutMS).
if ! docker run --rm -i --network "${NET}" --entrypoint=node -w /app "${IMAGE}" - <<'JS'
const assert = require("node:assert");
const { MongodbMonitorType } = require("/app/server/monitor-types/mongodb");
const { UP } = require("/app/src/util");
const url = "mongodb://mongo:27017/admin";

(async () => {
    const type = new MongodbMonitorType();
    const ping = {};
    await type.check({ databaseConnectionString: url }, ping);
    assert.strictEqual(ping.status, UP);

    const query = {};
    await type.check({
        databaseConnectionString: url,
        databaseQuery: '{"buildInfo": 1}',
        jsonPath: "$string(ok)",
        expectedValue: "1",
    }, query);
    assert.strictEqual(query.status, UP);

    // A wrong expectation must still fail, or UP proves nothing.
    await assert.rejects(type.check({
        databaseConnectionString: url,
        databaseQuery: '{"buildInfo": 1}',
        jsonPath: "$string(ok)",
        expectedValue: "nope",
    }, {}), /not equal to expected value/);
})().then(() => process.exit(0), (e) => { console.error(e); process.exit(1); });
JS
then
  echo "  ✗ MongoDB monitor failed against ${MONGO_IMAGE}; server log:" >&2
  docker logs "${NET}" 2>&1 | tail -10 >&2
  exit 1
fi
echo "  ✓ MongoDB monitor reports UP against ${MONGO_IMAGE} (ping, query + expected value)"
