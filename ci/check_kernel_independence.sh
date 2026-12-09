#!/bin/sh
# The kernel is usable on its own. stratus/http/inertia is an optional module
# of the layer: a program that imports types, exchange and router must compile
# with only src + vessel (no jot, no inertia) and keep the default
# problem+json renderer. This guards the layering as the Inertia work lands.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
nimony=${NIMONY:-nimony}
cd "$root"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/stratus-kernel.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/kernel.nim" <<'EOF'
import std/syncio
import std/http/httpmsg
import vessel
import stratus/http/types
import stratus/http/exchange
import stratus/http/router

var g = newGraph()
let x = newExchange(
  Request(meth: "GET", methodTag: TagId(0'u32), path: "/", query: "",
          headers: newSeq[Header](), body: "", peer: ""),
  resolver(g), newHttpTags())
let r = problemJson().render(x, internal("x"))
if r.status != 500:
  echo "wrong status"
  quit 1
echo r.status
EOF

if ! "$nimony" c -r -p:"$root/src" -p:"$root/deps/vessel/src" "$tmp/kernel.nim" >"$tmp/out" 2>&1; then
  echo "kernel-independence: FAIL (kernel did not compile without jot)"
  cat "$tmp/out"
  exit 1
fi
if [ "$(tail -n 1 "$tmp/out")" != "500" ]; then
  echo "kernel-independence: FAIL (problemJson did not answer 500)"
  cat "$tmp/out"
  exit 1
fi

for f in types exchange router json middleware assets view; do
  if grep -nE '^[[:space:]]*(import|export).*inertia' "$root/src/stratus/http/$f.nim" >/dev/null 2>&1; then
    echo "kernel-independence: FAIL (kernel module $f.nim imports inertia)"
    exit 1
  fi
  if grep -nE '^[[:space:]]*(import|export).*glyph' "$root/src/stratus/http/$f.nim" >/dev/null 2>&1; then
    echo "kernel-independence: FAIL (kernel module $f.nim imports glyph)"
    exit 1
  fi
done

# requestid is the only module allowed to reach the glyph leaf.
if grep -rlE '^[[:space:]]*(import|export).*glyph' "$root/src/stratus" | grep -v '/requestid.nim$' >/dev/null 2>&1; then
  echo "kernel-independence: FAIL (glyph is imported outside requestid)"
  grep -rlE '^[[:space:]]*(import|export).*glyph' "$root/src/stratus" | grep -v '/requestid.nim$' | head -10
  exit 1
fi

# anchor and helm are siblings above the kernel. The kernel may expose the
# hooks they use (Headers.getAll, Request.peer, pending-header merge) but it
# must never import either package.
if grep -rnE '^[[:space:]]*(import|export).*(anchor|helm)' "$root/src/stratus" >/dev/null 2>&1; then
  echo "kernel-independence: FAIL (stratus imports anchor/helm)"
  grep -rnE '^[[:space:]]*(import|export).*(anchor|helm)' "$root/src/stratus" | head -10
  exit 1
fi

# loam is an example-only dependency. It is not in stratus.nimble and not on
# nimony.paths, so the kernel cannot import it by accident; this check keeps
# the rule explicit even when a developer adds a sibling loam path by hand.
if grep -rnE '^[[:space:]]*(import|export).*loam' "$root/src/stratus" >/dev/null 2>&1; then
  echo "kernel-independence: FAIL (stratus imports loam)"
  grep -rnE '^[[:space:]]*(import|export).*loam' "$root/src/stratus" | head -10
  exit 1
fi

# The asset value is std only. A program that imports it must compile with
# just src: no vessel, no jot, no HTTP kernel. This is what lets folio/site
# depend on it without losing its framework-free manifest.
cat > "$tmp/assets.nim" <<'EOF'
import std/[syncio, result]
import stratus/assets

let a = case assetsOf("tests/static", ["site.css"])
  of Ok(x): x
  of Err(e): quit("load failed: " & $e)
echo a.count
EOF

if ! "$nimony" c -r -p:"$root/src" "$tmp/assets.nim" >"$tmp/assets.out" 2>&1; then
  echo "kernel-independence: FAIL (stratus/assets needs more than src)"
  cat "$tmp/assets.out"
  exit 1
fi
if [ "$(tail -n 1 "$tmp/assets.out")" != "1" ]; then
  echo "kernel-independence: FAIL (stratus/assets did not load the fixture)"
  cat "$tmp/assets.out"
  exit 1
fi

echo "kernel-independence: ok"
