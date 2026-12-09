#!/bin/sh
# Every example must compile with the toolchain that runs the tests. This is
# a compile-only check; the integration scripts exercise hello and inertia/app.
# Examples are also the compile test for documentation snippets: a snippet
# that is not represented here or in tests is documentation debt.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
nimony=${NIMONY:-nimony}
cd "$root"


"$nimony" c -o:"$root/nimcache/check-hello" examples/hello/main.nim
"$nimony" c -o:"$root/nimcache/check-inertia-hello" examples/inertia/hello/main.nim
"$nimony" c -o:"$root/nimcache/check-inertia-styled" examples/inertia/styled/main.nim
# inertia/live (needs pulse) and inertia/session (needs helm+anchor) were
# full-stack demos; they live in the nim-nation/examples repo (stratus
# must stay standalone).
"$nimony" c -o:"$root/nimcache/check-http-features" examples/http-features/main.nim
"$nimony" c -o:"$root/nimcache/check-static-spa" examples/static-spa/main.nim

echo "examples: ok"
