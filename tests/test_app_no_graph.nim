import std/[syncio, assertions]
import std/result
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

proc h(x: Exchange) {.passive.} = x.respond(text("ok"))

proc sealOrDie(a: App): Sealed =
  case a.seal()
  of Ok(s): s
  of Err(e): raiseAssert("seal failed: " & $e)

# Happy path: stratus() with no Graph creates a fresh empty one.
let app = stratus().mount(group("/api").get("/health", h))
let sealed = sealOrDie(app)
eqInt(sealed.manifest.routes.len, 1, "no-graph route count")
eqStr(sealed.manifest.routes[0].meth, "GET", "no-graph method")
eqStr(sealed.manifest.routes[0].path, "/api/health", "no-graph path")

# Explicit Graph keeps working (backward compatible).
var g = newGraph()
let app2 = stratus(g).mount(group("/api").get("/health", h))
let sealed2 = sealOrDie(app2)
eqInt(sealed2.manifest.routes.len, 1, "explicit-graph route count")
eqStr(sealed2.manifest.routes[0].path, "/api/health", "explicit-graph path")
check(app2.graph == g, "explicit graph is the one installed")

finish()
