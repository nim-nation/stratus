import std/[syncio, assertions, strutils]
import std/result
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

proc getH(x: Exchange) {.passive.} = x.respond(text("get"))
proc postH(x: Exchange) {.passive.} = x.respond(text("post"))
proc putH(x: Exchange) {.passive.} = x.respond(text("put"))
proc deleteH(x: Exchange) {.passive.} = x.respond(text("delete"))
proc patchH(x: Exchange) {.passive.} = x.respond(text("patch"))
proc genericH(x: Exchange) {.passive.} = x.respond(text("generic"))

var g = newGraph()
let tags = newHttpTags()
let app = stratus(g).mount("/", routes()
  .get("/verbs", getH)
  .post("/verbs", postH)
  .put("/verbs", putH)
  .delete("/verbs", deleteH)
  .patch("/verbs", patchH)
  .route("GET", "/generic").handle(genericH)
  .route("PATCH", tag(mPatch), "/tagged").handle(patchH))

proc sealOrDie(a: App): Sealed =
  case a.seal()
  of Ok(s): result = s
  of Err(e): raiseAssert("seal failed: " & $e)

let sealed = sealOrDie(app)

proc drive(s: Sealed; meth: string; path: string; mt = TagId(0'u32)): Exchange =
  let req = Request(meth: meth, methodTag: mt, path: path, query: "",
                    headers: newSeq[Header](), body: "", peer: "")
  let x = newExchange(req, resolver(g), tags)
  s.dispatch(x)
  result = x

# All five helpers route by the string fallback.
eqStr(drive(sealed, "GET", "/verbs").pending.data, "get", "get route")
eqStr(drive(sealed, "POST", "/verbs").pending.data, "post", "post route")
eqStr(drive(sealed, "PUT", "/verbs").pending.data, "put", "put route")
eqStr(drive(sealed, "DELETE", "/verbs").pending.data, "delete", "delete route")
eqStr(drive(sealed, "PATCH", "/verbs").pending.data, "patch", "patch route")

# The generic RouteDef builder works with a method string...
eqStr(drive(sealed, "GET", "/generic").pending.data, "generic", "route(meth, path)")

# ...and with an explicit TagId (the fast path).
let tagged = drive(sealed, "", "/tagged", tag(mPatch))
eqStr(tagged.pending.data, "patch", "route(meth, tag, path)")

# A known path with the wrong method is a 404.
eqInt(drive(sealed, "PUT", "/generic").pending.status, 404, "wrong method is a 404")

# The manifest sees all seven routes.
eqInt(sealed.routeCount, 7, "route count")
eqInt(sealed.manifest.routes.len, 7, "manifest count")

finish()