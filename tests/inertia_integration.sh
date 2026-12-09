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
# Home does not defer anything: deferred props live on /labs/props so the
# merged feed's "Load more" stays a single request.
grep -q '"deferredProps":{}' "$root/nimcache/inertia-it.json" || fail "home has no deferred props"

# 3. Stale asset version: 409 + X-Inertia-Location, same URL.
headers=$(curl -sS -D - -o /dev/null --max-time 3 \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 0' "$base/users")
echo "$headers" | tr -d '\r' | grep -q '^HTTP/1.1 409' || fail "stale status"
echo "$headers" | tr -d '\r' | grep -qi '^x-inertia-location: /users' || fail "stale location"

# 4. Partial reload: only the named prop (plus always and shared).
body=$(visit -H 'X-Inertia-Partial-Component: Labs/Props' -H 'X-Inertia-Partial-Data: stats' "$base/labs/props")
echo "$body" | grep -q '"stats":{' || fail "partial stats"
echo "$body" | grep -q '"lazy"' && fail "partial leaked lazy"
echo "$body" | grep -q '"deferredProps":{}' || fail "partial deferred empty"

# 5. Deferred metadata is not computed on a full load; optional is absent too.
body=$(visit "$base/labs/props")
echo "$body" | grep -q '"component":"Labs/Props"' || fail "labs props component"
echo "$body" | grep -q '"deferredProps":{"default":\["stats"\]}' || fail "labs props deferred metadata"
echo "$body" | grep -q '"stats":{' && fail "deferred computed on full load"
echo "$body" | grep -q '"lazy":' && fail "optional computed on full load"

# 5b. /labs: client helpers. The server tick changes on every response, the
# Form echoes its note through the redirect and the API echoes the posted name.
body=$(visit "$base/labs")
echo "$body" | grep -q '"component":"Labs"' || fail "labs component"
echo "$body" | grep -q '"servedTick":' || fail "labs served tick"
echo "$body" | grep -q '"deferredProps":{}' || fail "labs declares no deferred props"

headers=$(curl -sS -D - -o /dev/null --max-time 3 -X POST \
  -H 'Content-Type: application/json' \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  -d '{"note":"hola"}' "$base/labs/submit")
echo "$headers" | tr -d '\r' | grep -q '^HTTP/1.1 303' || fail "labs submit status"
echo "$headers" | tr -d '\r' | grep -qi '^location: /labs?sent=hola' || fail "labs submit location"

body=$(visit "$base/labs?sent=hola")
echo "$body" | grep -q '"sent":"hola"' || fail "labs sent prop"

body=$(curl -sS --max-time 3 -X POST -H 'Content-Type: application/json' \
  -d '{"name":"Ada"}' "$base/labs/api")
echo "$body" | grep -q '"ok":true' || fail "labs api ok"
echo "$body" | grep -q '"received":{"name":"Ada"}' || fail "labs api echo"

# 5c. The tick is a real counter: two responses differ.
tick_one=$(echo "$body" | grep -o '"servedTick":[0-9]*' | head -1 | cut -d: -f2)
tick_two=$(visit "$base/labs" | grep -o '"servedTick":[0-9]*' | head -1 | cut -d: -f2)
[ -n "$tick_one" ] && [ -n "$tick_two" ] || fail "labs tick missing"
[ "$tick_one" != "$tick_two" ] || fail "labs tick did not advance"

# 5d. A partial reload that leaves the deferred prop out still advertises it:
# that is the extra request core fires. Asking for it in the same partial
# reload resolves it and drops it from the metadata (the documented escape).
body=$(visit -H 'X-Inertia-Partial-Component: Labs/Props' \
  -H 'X-Inertia-Partial-Data: message' "$base/labs/props")
echo "$body" | grep -q '"stats":{' && fail "unrequested deferred computed"
echo "$body" | grep -q '"deferredProps":{"default":\["stats"\]}' || fail "re-defer metadata"

body=$(visit -H 'X-Inertia-Partial-Component: Labs/Props' \
  -H 'X-Inertia-Partial-Data: message,stats' "$base/labs/props")
echo "$body" | grep -q '"stats":{' || fail "combined partial stats"
echo "$body" | grep -q '"deferredProps":{}' || fail "combined partial deferred empty"

# 5e. The optional prop only travels when asked for.
body=$(visit -H 'X-Inertia-Partial-Component: Labs/Props' \
  -H 'X-Inertia-Partial-Data: lazy' "$base/labs/props")
echo "$body" | grep -q '"lazy":"Loaded only when visible"' || fail "optional lazy"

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

# 12. The adapter serves the built UI it was given (skipped in a clean
# clone: ui/dist is gitignored). The shell links the CSS Vite extracted and
# /assets/* answers from memory, with the static cache policy.
if [ -f "$root/examples/inertia/ui/dist/assets/app.js" ]; then
  headers=$(curl -sS -D - -o "$root/nimcache/inertia-it.js" --max-time 3 "$base/assets/app.js")
  echo "$headers" | tr -d '\r' | grep -q '^HTTP/1.1 200' || fail "asset status"
  echo "$headers" | tr -d '\r' | grep -qi '^content-type: text/javascript' || fail "asset type"
  echo "$headers" | tr -d '\r' | grep -qi '^cache-control: no-cache' || fail "asset cache"
  echo "$headers" | tr -d '\r' | grep -qi '^etag: W/' || fail "asset etag"
  cmp -s "$root/nimcache/inertia-it.js" "$root/examples/inertia/ui/dist/assets/app.js" || fail "asset bytes"

  headers=$(curl -sS -D - -o /dev/null --max-time 3 "$base/assets/app.css")
  echo "$headers" | tr -d '\r' | grep -qi '^content-type: text/css' || fail "css type"
  grep -q 'href="/assets/app.css"' "$root/nimcache/inertia-it.html" || fail "shell links the css"

  headers=$(curl -sS -D - -o /dev/null --max-time 3 "$base/assets/nope.js")
  echo "$headers" | tr -d '\r' | grep -q '^HTTP/1.1 404' || fail "unknown asset status"
  echo "$headers" | tr -d '\r' | grep -qi '^content-type: application/problem+json' || fail "unknown asset type"
fi

rm -f "$root/nimcache/inertia-it.html" "$root/nimcache/inertia-it.json" "$root/nimcache/inertia-it-500.json" "$root/nimcache/inertia-it-nope.html" "$root/nimcache/inertia-it-413.json" "$root/nimcache/inertia-it.js"
echo "inertia integration: ok"
