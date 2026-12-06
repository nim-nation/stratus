#!/bin/sh
# Every example must compile with the toolchain that runs the tests. This is
# a compile-only check; the integration scripts exercise hello and inertia/app.
# Examples are also the compile test for documentation snippets: a snippet
# that is not represented here or in tests is documentation debt.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
nimony=${NIMONY:-nimony}
cd "$root"

loam="$root/../loam/src"

"$nimony" c -p:"$loam" -o:"$root/nimcache/check-hello" examples/hello/main.nim
"$nimony" c -p:"$loam" -o:"$root/nimcache/check-inertia-hello" examples/inertia/hello/main.nim
"$nimony" c -p:"$loam" -o:"$root/nimcache/check-inertia-styled" examples/inertia/styled/main.nim
"$nimony" c -p:"$root/../pulse/src" -o:"$root/nimcache/check-inertia-live" examples/inertia/live/main.nim
"$nimony" c -p:"$root/../helm/src" -p:"$root/../anchor/src" -o:"$root/nimcache/check-inertia-session" examples/inertia/session/main.nim
"$nimony" c -p:"$loam" -o:"$root/nimcache/check-http-features" examples/http-features/main.nim

echo "examples: ok"
