import std/[syncio, strutils]
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

type Dto = object
  id: int
proc intoResponse(d: Dto): Response =
  json("{\"id\":" & $d.id & "}")

proc mkReq(): Request =
  Request(meth: "GET", methodTag: TagId(0'u32), path: "/", query: "",
          headers: newSeq[Header](), body: "", peer: "")

var g = newGraph()
let tags = newHttpTags()
let r = resolver(g)

# First answer wins.
let x = newExchange(mkReq(), r, tags)
check(not x.isAnswered, "fresh exchange is unanswered")
x.respond(text("first"))
check(x.isAnswered, "answered after respond")
eqInt(x.pending.status, 200, "first status")
x.respond(text("second", 500))
eqInt(x.pending.status, 200, "second respond ignored")
eqStr(x.pending.data, "first", "first body kept")

# fail uses the mounted renderer.
let y = newExchange(mkReq(), r, tags)
y.fail(notFound("thing"))
eqInt(y.pending.status, 404, "fail status")
check(y.pending.data.contains("thing"), "fail body")

# fail after an answer is ignored.
let z = newExchange(mkReq(), r, tags)
z.respond(text("ok"))
z.fail(internal("boom"))
eqInt(z.pending.status, 200, "fail after respond ignored")

# generic respond through IntoResponse.
let w = newExchange(mkReq(), r, tags)
w.respond(Dto(id: 3))
check(w.pending.data.contains("\"id\":3"), "generic respond")

# Headers staged before respond survive: a cookie set before the
# terminal response must reach the client.
let u = newExchange(mkReq(), r, tags)
u.pending.headers.add("Set-Cookie", "sid=abc; Path=/")
u.respond(text("ok"))
eqStr(u.pending.headers.get("set-cookie"), "sid=abc; Path=/", "pending header survives respond")
eqStr(u.pending.data, "ok", "respond body kept")

# A custom renderer replaces the default.
let v = newExchange(mkReq(), r, tags)
v.renderer = faultText()
v.fail(forbidden("nope"))
eqStr(v.pending.headers.get("content-type"), "text/plain; charset=utf-8", "custom renderer")

finish()
