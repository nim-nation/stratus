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
"$nimony" c -o:"$bin" examples/inertia/app/main.nim
[ -x "$bin" ] || { echo "inertia integration: FAIL (no binary)"; exit 1; }

STRATUS_PORT=$port "$bin" > "${TMPDIR:-/tmp}/inertia-it.log" 2>&1 &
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

rm -f "$root/nimcache/inertia-it.html" "$root/nimcache/inertia-it.json"
echo "inertia integration: ok"