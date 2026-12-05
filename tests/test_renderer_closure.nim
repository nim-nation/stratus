import std/[syncio, assertions, strutils]
import std/result
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

func prefixed(prefix: string): FaultRenderer =
  result = renderer(proc (x: Exchange; f: Fault): Response {.closure.} =
    text(prefix & detailOf(f), statusOf(f)))

proc boom(x: Exchange) {.passive.} =
  x.fail(notFound("thing"))

proc ok(x: Exchange) {.passive.} =
  x.respond(text("ok"))

var g = newGraph()
let tags = newHttpTags()
let app = stratus(g)
  .mount("/api", routes()
    .render(prefixed("api: "))
    .get("/ok", ok)
    .get("/boom", boom))

let sealed =
  case app.seal()
  of Ok(s): s
  of Err(e): raiseAssert("seal failed: " & $e)

proc drive(s: Sealed; path: string): Exchange =
  let req = Request(meth: "GET", methodTag: TagId(0'u32), path: path, query: "",
                    headers: newSeq[Header](), body: "", peer: "")
  let x = newExchange(req, resolver(g), tags)
  s.dispatch(x)
  result = x

let a = drive(sealed, "/api/boom")
eqInt(a.pending.status, 404, "handler fault status")
check(a.pending.data.startsWith("api: "), "renderer captured prefix")
check(a.pending.data.contains("thing"), "renderer kept fault detail")

let b = drive(sealed, "/api/nope")
eqInt(b.pending.status, 404, "miss status")
check(b.pending.data.startsWith("api: "), "mounted renderer closure")

let c = drive(sealed, "/api/ok")
eqInt(c.pending.status, 200, "ok status")
eqStr(c.pending.data, "ok", "ok body")

finish()