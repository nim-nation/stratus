#!/bin/sh
# End-to-end Inertia: compile the demo, start it on a private port, and drive
# both representations with curl. This is the test that proves the headers,
# the page object, the version handshake and the partial reload rules agree
# with what @inertiajs/core expects.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
nimony=${NIMONY:-nimony}
port=${STRATUS_PORT:-18083}
cd "$root"

bin="$root/nimcache/inertia-it-app"
rm -f "$bin"
"$nimony" c -p:"$root/../loam/src" -o:"$bin" examples/inertia/app/main.nim
[ -x "$bin" ] || { echo "inertia integration: FAIL (no binary)"; exit 1; }

STRATUS_PORT=$port STRATUS_BODY_LIMIT=64 "$bin" > "${TMPDIR:-/tmp}/inertia-it.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null || true' EXIT INT TERM
sleep 1

fail() { echo "inertia integration: FAIL $1"; exit 1; }
base="localhost:$port"

# 1. First paint: HTML shell with the page embedded.
headers=$(curl -sS -D - -o "$root/nimcache/inertia-it.html" --max-time 3 "$base/")
echo "$headers" | tr -d '\r' | grep -qi '^content-type: text/html' || fail "html content type"
echo "$headers" | tr -d '\r' | grep -qi '^vary: x-inertia' || fail "html vary"
grep -q 'data-page="app"' "$root/nimcache/inertia-it.html" || fail "html page script"
grep -q '"component":"Home"' "$root/nimcache/inertia-it.html" || fail "html page object"

# 2. Inertia visit: JSON page with the protocol header.
visit() {
  curl -sS --max-time 3 -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' "$@"
}
headers=$(curl -sS -D - -o "$root/nimcache/inertia-it.json" --max-time 3 \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' "$base/")
echo "$headers" | tr -d '\r' | grep -qi '^x-inertia: true' || fail "json x-inertia"
grep -q '"component":"Home"' "$root/nimcache/inertia-it.json" || fail "json component"
grep -q '"errors":{}' "$root/nimcache/inertia-it.json" || fail "json errors bag"
grep -q '"deferredProps":{"default":\["stats"\]}' "$root/nimcache/inertia-it.json" || fail "json deferred metadata"

# 3. Stale asset version: 409 + X-Inertia-Location, same URL.
headers=$(curl -sS -D - -o /dev/null --max-time 3 \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 0' "$base/users")
echo "$headers" | tr -d '\r' | grep -q '^HTTP/1.1 409' || fail "stale status"
echo "$headers" | tr -d '\r' | grep -qi '^x-inertia-location: /users' || fail "stale location"

# 4. Partial reload: only the named prop (plus always and shared, not feed).
body=$(visit -H 'X-Inertia-Partial-Component: Home' -H 'X-Inertia-Partial-Data: stats' "$base/")
echo "$body" | grep -q '"stats":{' || fail "partial stats"
echo "$body" | grep -q '"feed"' && fail "partial leaked feed"
echo "$body" | grep -q '"deferredProps":{}' || fail "partial deferred empty"

# 5. Deferred metadata is not computed on a full load.
body=$(visit "$base/")
echo "$body" | grep -q '"stats":{' && fail "deferred computed on full load"

# 6. Path params and a real 404.
body=$(visit "$base/users/1")
echo "$body" | grep -q '"component":"Users/Show"' || fail "show component"
echo "$body" | grep -q '"name":"Ada Lovelace"' || fail "show user"
code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 3 \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' "$base/users/99")
[ "$code" = "404" ] || fail "missing user status $code"

# 7. Validation errors come back on the same page, in props.errors.
body=$(curl -sS --max-time 3 -X POST -H 'Content-Type: application/json' \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  -d '{"name":"","email":"nope"}' "$base/subscribe")
echo "$body" | grep -q '"component":"Subscribe"' || fail "error page"
echo "$body" | grep -q '"errors":{"name":"Tell us your name.","email":"Enter a valid email address."}' || fail "error bag"

# 8. A successful post is a 303, the status Inertia wants after a non-GET.
headers=$(curl -sS -D - -o /dev/null --max-time 3 -X POST \
  -H 'Content-Type: application/json' \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  -d '{"name":"Ada","email":"ada@example.com"}' "$base/subscribe")
echo "$headers" | tr -d '\r' | grep -q '^HTTP/1.1 303' || fail "redirect status"
echo "$headers" | tr -d '\r' | grep -qi '^location: /?welcome=Ada' || fail "redirect location"

# 9. The flash travels in the query string, statelessly.
body=$(visit "$base/?welcome=Ada")
echo "$body" | grep -q '"flash":{"success":"Welcome, Ada."}' || fail "flash"

# 10. Error pages: a fault becomes the Error component with the real status.
# A 500 hides its detail; a full navigation gets the same page as HTML.
body=$(visit "$base/users/99")
echo "$body" | grep -q '"component":"Error"' || fail "404 error page component"
echo "$body" | grep -q '"status":404' || fail "404 error page status"
echo "$body" | grep -q '"detail":"user 99"' || fail "404 error page detail"
echo "$body" | grep -q '"component":"Users/Show"' && fail "404 leaked the page"

body=$(visit "$base/admin")
echo "$body" | grep -q '"component":"Error"' || fail "403 error page"
echo "$body" | grep -q '"status":403' || fail "403 error page status"

headers=$(curl -sS -D - -o "$root/nimcache/inertia-it-500.json" --max-time 3 \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' "$base/boom")
echo "$headers" | tr -d '\r' | grep -q '^HTTP/1.1 500' || fail "500 status"
echo "$headers" | tr -d '\r' | grep -qi '^x-inertia: true' || fail "500 x-inertia"
grep -q '"component":"Error"' "$root/nimcache/inertia-it-500.json" || fail "500 error page"
grep -q '"message":"Internal Server Error"' "$root/nimcache/inertia-it-500.json" || fail "500 message"
grep -q 'intentional fault' "$root/nimcache/inertia-it-500.json" && fail "500 leaked its detail"
grep -q '"detail"' "$root/nimcache/inertia-it-500.json" && fail "500 has a detail prop"

# A typo URL, full navigation: the branded HTML shell with status 404.
headers=$(curl -sS -D - -o "$root/nimcache/inertia-it-nope.html" --max-time 3 "$base/nope")
echo "$headers" | tr -d '\r' | grep -q '^HTTP/1.1 404' || fail "html 404 status"
echo "$headers" | tr -d '\r' | grep -qi '^content-type: text/html' || fail "html 404 type"
grep -q 'data-page="app"' "$root/nimcache/inertia-it-nope.html" || fail "html 404 shell"
grep -q '"component":"Error"' "$root/nimcache/inertia-it-nope.html" || fail "html 404 page"

# The same typo URL during an Inertia visit: a JSON page, not problem JSON.
body=$(visit "$base/nope")
echo "$body" | grep -q '"component":"Error"' || fail "visit 404 component"
echo "$body" | grep -q '"status":404' || fail "visit 404 status"

# 11. A body over Config.bodyLimit is a 413 before dispatch, so it stays
# problem+json even for an Inertia visit (no X-Inertia page).
headers=$(curl -sS -D - -o "$root/nimcache/inertia-it-413.json" --max-time 3 \
  -X POST -H 'Content-Type: application/json' \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  --data-binary '{"pad":"this body is deliberately longer than the sixty four byte limit"}' \
  "$base/subscribe")
echo "$headers" | tr -d '\r' | grep -q '^HTTP/1.1 413' || fail "413 status"
echo "$headers" | tr -d '\r' | grep -qi '^content-type: application/problem+json' || fail "413 problem type"
echo "$headers" | tr -d '\r' | grep -qi '^x-inertia:' && fail "413 must not be an inertia page"
grep -q '"title":"Payload Too Large"' "$root/nimcache/inertia-it-413.json" || fail "413 body"

rm -f "$root/nimcache/inertia-it.html" "$root/nimcache/inertia-it.json" "$root/nimcache/inertia-it-500.json" "$root/nimcache/inertia-it-nope.html" "$root/nimcache/inertia-it-413.json"
echo "inertia integration: ok"
