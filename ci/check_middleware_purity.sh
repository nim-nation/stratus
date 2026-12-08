#!/bin/sh
# Middleware factories run at seal(), not per request. Their value type carries
# `noSideEffect`, so an impure proc cannot become a Middleware. A factory
# written as a `func` also has its body checked: no echo, no passive calls.
# These probes keep both guarantees honest.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
nimony=${NIMONY:-nimony}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/stratus-mw.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/pure.nim" <<'EOF'
import vessel
import stratus/http

func stamp(h: Handler): Middleware =
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      h(x)
      next(x)

proc h(x: Exchange) {.passive.} = discard
let mws: seq[Middleware] = @[stamp(h)]
discard mws.len
EOF

cat > "$tmp/impure_value.nim" <<'EOF'
import std/syncio
import vessel
import stratus/http

proc stamp(next: Handler): Handler =
  result = proc (x: Exchange) {.passive, closure.} =
    next(x)

let mws: seq[Middleware] = @[stamp]
discard mws.len
EOF

cat > "$tmp/impure_func.nim" <<'EOF'
import std/syncio
import vessel
import stratus/http

func stamp(h: Handler): Middleware =
  echo "this would run at seal()"
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      h(x)
      next(x)

proc h(x: Exchange) {.passive.} = discard
let mws: seq[Middleware] = @[stamp(h)]
discard mws.len
EOF

cat > "$tmp/impure_passive.nim" <<'EOF'
import vessel
import stratus/http

proc noisy(x: Exchange) {.passive.} = discard

func stamp(h: Handler): Middleware =
  var x: Exchange = nil
  noisy(x)
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      h(x)
      next(x)

proc h(x: Exchange) {.passive.} = discard
let mws: seq[Middleware] = @[stamp(h)]
discard mws.len
EOF

cd "$root"
if ! "$nimony" c -p:"$root/src" -p:"$root/deps/vessel/src" -p:"$root/deps/jot/src" -p:"$root/deps/glyph/src" "$tmp/pure.nim" >/dev/null 2>&1; then
  echo "middleware-purity: FAIL (pure factory did not compile)"
  exit 1
fi

for bad in impure_value impure_func impure_passive; do
  if "$nimony" c -p:"$root/src" -p:"$root/deps/vessel/src" -p:"$root/deps/jot/src" -p:"$root/deps/glyph/src" "$tmp/$bad.nim" >/dev/null 2>&1; then
    echo "middleware-purity: FAIL ($bad compiled)"
    exit 1
  fi
done

echo "middleware-purity: ok"