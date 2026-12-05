import std/[syncio, assertions]
import std/result
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

proc rootH(x: Exchange) {.passive.} = x.respond(text("root"))
proc usersH(x: Exchange) {.passive.} = x.respond(text("users"))
proc userH(x: Exchange) {.passive.} = x.respond(text("user " & x.pathParam("id")))
proc postH(x: Exchange) {.passive.} =
  x.respond(text(x.pathParam("id") & "/" & x.pathParam("post")))
proc fileH(x: Exchange) {.passive.} = x.respond(text("file " & x.pathParam("name")))
proc leakXH(x: Exchange) {.passive.} = x.respond(text("x " & x.pathParam("id")))
proc leakYH(x: Exchange) {.passive.} = x.respond(text("y " & x.pathParam("name")))

var g = newGraph()
let tags = newHttpTags()
let app = stratus(g).mount("/", routes()
  .get("/", rootH)
  .get("/users", usersH)
  .get("/users/:id", userH)
  .get("/users/:id/posts/:post", postH)
  .get("/files/:name", fileH)
  .get("/leak/:id/x", leakXH)
  .get("/leak/:name", leakYH))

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

eqStr(drive(sealed, "GET", "/").pending.data, "root", "root route")
eqStr(drive(sealed, "GET", "/users").pending.data, "users", "static route")
eqStr(drive(sealed, "GET", "/users/7").pending.data, "user 7", "one param")
eqStr(drive(sealed, "GET", "/users/7/posts/9").pending.data, "7/9", "two params")
eqStr(drive(sealed, "GET", "/files/a.txt").pending.data, "file a.txt", "file param")

# Trailing slash is the same route: splitPath ignores empty segments.
eqStr(drive(sealed, "GET", "/users/").pending.data, "users", "trailing slash")

# A failed match attempt must not leave params for the next route.
let leak = drive(sealed, "GET", "/leak/7")
eqStr(leak.pending.data, "y 7", "later route matched")
eqInt(leak.params.len, 1, "no leaked params")

# Misses.
eqInt(drive(sealed, "GET", "/nope").pending.status, 404, "unknown path")
eqInt(drive(sealed, "POST", "/users").pending.status, 404, "method mismatch")
eqInt(drive(sealed, "GET", "/users/7/extra").pending.status, 404, "extra segment")

finish()
