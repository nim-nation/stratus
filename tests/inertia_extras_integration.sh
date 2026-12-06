#!/bin/sh
# Live props and sessions: the two vertical slices that need pulse and helm.
# Build both examples, start them, and check the page objects with curl.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
nimony=${NIMONY:-nimony}
cd "$root"
mkdir -p nimcache

"$nimony" c -p:"$root/../pulse/src" -o:nimcache/it-inertia-live \
  examples/inertia/live/main.nim
"$nimony" c -p:"$root/../helm/src" -p:"$root/../anchor/src" -o:nimcache/it-inertia-session \
  examples/inertia/session/main.nim

STRATUS_PORT=18084 ./nimcache/it-inertia-live >/tmp/it-inertia-live.log 2>&1 &
live_pid=$!
STRATUS_PORT=18086 ./nimcache/it-inertia-session >/tmp/it-inertia-session.log 2>&1 &
session_pid=$!
cleanup() {
  kill "$live_pid" "$session_pid" 2>/dev/null || true
  wait "$live_pid" "$session_pid" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

sleep 1

fail() {
  echo "inertia extras integration: FAIL: $1"
  exit 1
}

# ---- live props ----------------------------------------------------------
live_page=$(curl -s -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  http://127.0.0.1:18084/)
echo "$live_page" | grep -q '"liveProps":{"messages"' || fail "liveProps metadata"
echo "$live_page" | grep -q '"channel":{"type":"public","name":"chat"}' || fail "live channel"

curl -s -o /dev/null -X POST -H 'Content-Type: application/json' \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' -H 'X-Socket-Id: it-tab' \
  -d '{"text":"integration message"}' http://127.0.0.1:18084/messages

live_after=$(curl -s -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  http://127.0.0.1:18084/)
echo "$live_after" | grep -q 'integration message' || fail "live message stored"

# ---- sessions ------------------------------------------------------------
jar=$(mktemp "${TMPDIR:-/tmp}/inertia-session.XXXXXX")
trap 'rm -f "$jar"; cleanup' EXIT INT TERM

bad=$(curl -s -i -c "$jar" -X POST -H 'Content-Type: application/json' \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  -d '{"name":"","email":"bad"}' http://127.0.0.1:18086/subscribe)
echo "$bad" | grep -q '303 See Other' || fail "session error redirect"
echo "$bad" | grep -qi '^Set-Cookie: sid=' || fail "session cookie"

errors=$(curl -s -b "$jar" -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  http://127.0.0.1:18086/subscribe)
echo "$errors" | grep -q '"name":"Tell us your name."' || fail "session name error"
echo "$errors" | grep -q '"email":"Enter a valid email address."' || fail "session email error"

ok=$(curl -s -i -b "$jar" -c "$jar" -X POST -H 'Content-Type: application/json' \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  -d '{"name":"Ada","email":"ada@example.com"}' http://127.0.0.1:18086/subscribe)
echo "$ok" | grep -q '303 See Other' || fail "session success redirect"

flash=$(curl -s -b "$jar" -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  http://127.0.0.1:18086/subscribe)
echo "$flash" | grep -q '"flash":{"success":"Welcome, Ada."}' || fail "session flash"

fragment=$(curl -s -i -b "$jar" -c "$jar" -H 'X-Inertia: true' \
  -H 'X-Inertia-Version: 1' http://127.0.0.1:18086/fragment)
echo "$fragment" | grep -q '409 Conflict' || fail "fragment status"
echo "$fragment" | grep -qi '^X-Inertia-Redirect: /subscribe#plans' || fail "fragment header"

preserve=$(curl -s -b "$jar" -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  http://127.0.0.1:18086/subscribe)
echo "$preserve" | grep -q '"preserveFragment":true' || fail "preserveFragment"

echo "inertia extras integration: ok"