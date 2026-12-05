import std/[syncio, assertions]
import std/result
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

proc staticH(x: Exchange) {.passive.} = x.respond(text("static"))
proc paramH(x: Exchange) {.passive.} = x.respond(text("param " & x.pathParam("x")))
proc deepH(x: Exchange) {.passive.} = x.respond(text("deep"))
proc idH(x: Exchange) {.passive.} = x.respond(text("id " & x.pathParam("id")))
proc nameH(x: Exchange) {.passive.} = x.respond(text("name " & x.pathParam("name")))
proc postH(x: Exchange) {.passive.} = x.respond(text("post"))

var g = newGraph()
let tags = newHttpTags()
let app = stratus(g).mount("/", routes()
  # :param registered first; the static route still wins at /who/users.
  .get("/who/:x", paramH)
  .get("/who/users", staticH)
  # Static branch dead-ends at /a/b (no /c); backtrack to /a/:x.
  .get("/a/b/c", deepH)
  .get("/a/:x", paramH)
  # One merged :param node, different names per route.
  .get("/m/:id/x", idH)
  .get("/m/:name", nameH)
  # The static terminal only has POST; the :param branch answers GET.
  .post("/verb", postH)
  .get("/verb/:x", paramH)
  .get("/", staticH))

proc sealOrDie(a: App): Sealed =
  case a.seal()
  of Ok(s): result = s
  of Err(e): raiseAssert("seal failed: " & $e)

let sealed = sealOrDie(app)

proc drive(s: Sealed; meth, path: string): Exchange =
  let req = Request(meth: meth, methodTag: TagId(0'u32), path: path, query: "",
                    headers: newSeq[Header](), body: "", peer: "")
  let x = newExchange(req, resolver(g), tags)
  s.dispatch(x)
  result = x

# Static beats :param at the same depth, regardless of insertion order.
eqStr(drive(sealed, "GET", "/who/users").pending.data, "static", "static beats param")
eqStr(drive(sealed, "GET", "/who/7").pending.data, "param 7", "param fallback")

# A static branch that dead-ends backtracks into the :param branch.
eqStr(drive(sealed, "GET", "/a/b").pending.data, "param b", "backtrack to param")
eqStr(drive(sealed, "GET", "/a/b/c").pending.data, "deep", "static deep")

# Two routes share the :param node; each keeps its own parameter name.
eqStr(drive(sealed, "GET", "/m/7").pending.data, "name 7", "merged param name")
eqStr(drive(sealed, "GET", "/m/7/x").pending.data, "id 7", "merged param id")

# A method mismatch at a terminal backtracks to another branch.
eqStr(drive(sealed, "GET", "/verb/1").pending.data, "param 1", "method backtrack")
eqStr(drive(sealed, "POST", "/verb").pending.data, "post", "post static")
eqInt(drive(sealed, "GET", "/verb").pending.status, 404, "no route for method")

# Repeated and trailing slashes are the same path.
eqStr(drive(sealed, "GET", "//who//users/").pending.data, "static", "slash normalization")
eqStr(drive(sealed, "GET", "/").pending.data, "static", "root route")

finish()
