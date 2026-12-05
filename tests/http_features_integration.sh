#!/bin/sh
# End-to-end HTTP feature tour: stream, empty, headers, redirect, custom
# IntoResponse/FaultRenderer, PUT/PATCH/DELETE, route/app middleware and
# run(sealed, cfg). Complements integration.sh (hello) and the Inertia one.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
nimony=${NIMONY:-nimony}
port=${STRATUS_PORT:-18085}
cd "$root"

bin="$root/nimcache/http-features-it"
rm -f "$bin"
"$nimony" c -o:"$bin" examples/http-features/main.nim
[ -x "$bin" ] || { echo "http-features integration: FAIL (no binary)"; exit 1; }

STRATUS_PORT=$port "$bin" > "${TMPDIR:-/tmp}/http-features-it.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null || true' EXIT INT TERM
sleep 1

fail() { echo "http-features integration: FAIL $1"; exit 1; }
base="localhost:$port"

grep -q "GET /health" "${TMPDIR:-/tmp}/http-features-it.log" || fail "manifest GET at startup"
grep -q "PATCH /resources/:id" "${TMPDIR:-/tmp}/http-features-it.log" || fail "manifest PATCH at startup"

body=$(curl -sS --max-time 3 "$base/health")
[ "$body" = '{"ok":true}' ] || fail "health: $body"
headers=$(curl -sS -D - -o /dev/null --max-time 3 "$base/health" | tr -d '\r')
echo "$headers" | grep -qi '^x-server: http-features' || fail "app onResponse"
echo "$headers" | grep -qi '^x-feature: on' || fail "app around"

code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 3 "$base/empty")
[ "$code" = "204" ] || fail "empty status $code"

body=$(curl -sS -D "$root/nimcache/http-features-header" --max-time 3 "$base/header")
[ "$body" = "with a header" ] || fail "header body: $body"
tr -d '\r' < "$root/nimcache/http-features-header" | grep -qi '^x-with-header: yes' || fail "withHeader"

headers=$(curl -sS -D - -o /dev/null --max-time 3 "$base/redirect")
echo "$headers" | tr -d '\r' | grep -q '^HTTP/1.1 303' || fail "redirect status"
echo "$headers" | tr -d '\r' | grep -qi '^location: /health' || fail "redirect location"

body=$(curl -sS --max-time 3 "$base/stream")
echo "$body" | grep -q '^# stratus' || fail "stream body"

body=$(curl -sS --max-time 3 "$base/resources/7")
[ "$body" = "GET 7" ] || fail "route middleware GET: $body"
body=$(curl -sS -X PUT --max-time 3 "$base/resources/7")
[ "$body" = "PUT 7" ] || fail "PUT: $body"
body=$(curl -sS -X PATCH --max-time 3 "$base/resources/7")
[ "$body" = "PATCH 7" ] || fail "PATCH: $body"
body=$(curl -sS -X DELETE --max-time 3 "$base/resources/7")
[ "$body" = "DELETE 7" ] || fail "DELETE: $body"

body=$(curl -sS -X PUT --max-time 3 "$base/resources/0")
[ "$body" = "PUT 0" ] || fail "PUT with param: $body"

body=$(curl -sS --max-time 3 "$base/guarded?demo=1")
[ "$body" = "guarded ok" ] || fail "guarded allowed: $body"
code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 3 "$base/guarded")
[ "$code" = "401" ] || fail "guarded denied: $code"

body=$(curl -sS --max-time 3 "$base/api/users/7")
[ "$body" = "user 7" ] || fail "custom IntoResponse/handler: $body"
body=$(curl -sS --max-time 3 "$base/api/nope")
echo "$body" | grep -q 'api: Not Found' || fail "custom FaultRenderer: $body"
body=$(curl -sS --max-time 3 "$base/api/v1/health")
[ "$body" = '{"ok":true}' ] || fail "nested group health: $body"
body=$(curl -sS --max-time 3 "$base/api/v1/nope")
echo "$body" | grep -q 'api: Not Found' || fail "inherited FaultRenderer: $body"
code=$(curl -sS -o "$root/nimcache/http-features-500" -w '%{http_code}' --max-time 3 "$base/api/boom")
[ "$code" = "500" ] || fail "custom 500 status: $code"
grep -q 'api: Internal Server Error' "$root/nimcache/http-features-500" || fail "custom 500 body"
grep -q 'feature demo' "$root/nimcache/http-features-500" && fail "custom 500 leaked detail"

body=$(curl -sS --max-time 3 "$base/internal/nope")
echo "$body" | grep -q 'Not Found: GET /internal/nope' || fail "faultText: $body"

rm -f "$root/nimcache/http-features-header" "$root/nimcache/http-features-500"
echo "http-features integration: ok"
