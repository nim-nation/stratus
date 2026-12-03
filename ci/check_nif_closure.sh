#!/bin/sh
# The layer boundary: compile a probe that imports only stratus/dep and read
# the compiler's own dependency graph. If the closure reaches http or serve,
# the "core knows no HTTP" invariant is broken.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
nimony=${NIMONY:-nimony}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/stratus-dep.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/probe.nim" <<'EOF'
import stratus/dep
let g = newGraph()
discard g.len
EOF

cd "$root"
if ! "$nimony" c -p:"$root/src" --depfile:"$tmp/dep.nif" "$tmp/probe.nim" >/dev/null 2>&1; then
  echo "nif-closure: FAIL (probe did not compile)"
  exit 1
fi

if grep -Eq 'stratus/(http|serve)(\.nim|/)|stratus\.nim' "$tmp/dep.nif"; then
  echo "nif-closure: FAIL (dep reaches http/serve)"
  grep -Eo '[^"]*stratus[^"]*' "$tmp/dep.nif" | sort -u
  exit 1
fi
echo "nif-closure: ok"
