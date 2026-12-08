#!/bin/sh
# Release build for the build job: the standalone examples (see
# ci/check_examples.sh for the same set, compile-only).
# BUILD_OUT is the artifact directory set by the build job in .github/workflows/ci.yml; it defaults to bin/ for a local run.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
nimony=${NIMONY:-nimony}
out=${BUILD_OUT:-bin}
mkdir -p "$out"
cd "$root"
for f in examples/hello/main.nim examples/http-features/main.nim examples/inertia/hello/main.nim examples/inertia/styled/main.nim examples/inertia/app/main.nim; do
  name=$(basename "$(dirname "$f")")
  echo "== $f"
  "$nimony" c -d:release -o:"$out/$name" "$f"
done
