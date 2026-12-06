#!/bin/sh
# End-to-end: compile the example, start it on a private port, hit it with
# curl. This is the test that proves the adapter, the seam and the router
# agree on what a response is.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
nimony=${NIMONY:-nimony}
port=${STRATUS_PORT:-18081}
cd "$root"

bin="$root/nimcache/stratus-it-main"
rm -f "$bin"
"$nimony" c -p:"$root/../loam/src" -o:"$bin" examples/hello/main.nim
[ -x "$bin" ] || { echo "integration: FAIL (no binary)"; exit 1; }

STRATUS_PORT=$port STRATUS_BODY_LIMIT=16 "$bin" > "${TMPDIR:-/tmp}/stratus-it.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null || true' EXIT INT TERM
sleep 1

body=$(curl -sS --max-time 3 "localhost:$port/api/health")
[ "$body" = "ok!" ] || { echo "integration: FAIL health: $body"; exit 1; }

body=$(curl -sS --max-time 3 "localhost:$port/api/v1/health")
[ "$body" = "ok!" ] || { echo "integration: FAIL nested group health: $body"; exit 1; }

headers=$(curl -sS -D - -o /dev/null --max-time 3 "localhost:$port/api/health" | tr -d '\r')
echo "$headers" | grep -qi '^x-stratus: demo' || { echo "integration: FAIL middleware header"; exit 1; }
echo "$headers" | grep -qi '^x-api: hello' || { echo "integration: FAIL group middleware header"; exit 1; }

headers=$(curl -sS -D - -o /dev/null --max-time 3 "localhost:$port/api/v1/health" | tr -d '\r')
echo "$headers" | grep -qi '^x-api: hello' || { echo "integration: FAIL inherited group middleware"; exit 1; }

code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 3 "localhost:$port/api/nope")
[ "$code" = "404" ] || { echo "integration: FAIL 404: $code"; exit 1; }

json=$(curl -sS --max-time 3 "localhost:$port/api/users/7")
echo "$json" | grep -q '"id":7' || { echo "integration: FAIL user: $json"; exit 1; }

# The body limit is Config.bodyLimit: oversized bodies are a 413 before dispatch.
body=$(curl -sS --max-time 3 -X POST --data-binary 'this body is longer than sixteen bytes'   "localhost:$port/api/health")
echo "$body" | grep -q '"title":"Payload Too Large"' || { echo "integration: FAIL 413 body: $body"; exit 1; }
echo "$body" | grep -q '"detail":"body exceeds 16 bytes"' || { echo "integration: FAIL 413 detail: $body"; exit 1; }

echo "integration: ok"
