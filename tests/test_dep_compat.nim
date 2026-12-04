import std/[syncio, result]
import stratus/dep
import ./compat_vessel
import ./harness

{.feature: "assumeSync".}

# stratus/dep is a shim over vessel: a key created through the old path is
# the same type the vessel package exposes.
var g = newGraph()
let k = g.value(Singleton, "compat", 41)
let r = resolver(g)
eqInt(r.get(k).get(-1), 41, "shim resolves")
eqInt(compatGet(r, k).get(-1), 41, "shim key is a vessel.Key")
finish()
