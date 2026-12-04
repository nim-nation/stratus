import std/[syncio, assertions]
import std/result
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

type Log = ref object
  items: seq[string]

proc record(l: Log; s: string) =
  l.items.add s

proc mw(log: Log; name: string): Handler =
  result = proc (x: Exchange) {.passive, closure.} =
    log.record(name)

proc handler(log: Log): Handler =
  result = proc (x: Exchange) {.passive, closure.} =
    log.record("handler")
    x.respond(text("ok"))

proc stopper(log: Log): Handler =
  result = proc (x: Exchange) {.passive, closure.} =
    log.record("stop")
    x.respond(text("stopped", 403))

proc drive(s: Sealed; path: string): Exchange =
  let req = Request(meth: "GET", methodTag: TagId(0'u32), path: path, query: "",
                    headers: newSeq[Header](), body: "", peer: "")
  let x = newExchange(req, resolver(newGraph()), newHttpTags())
  s.dispatch(x)
  result = x

# Order: app middleware, then mount middleware, then handler.
var g1 = newGraph()
let log1 = Log(items: @[])
let app1 = stratus(g1)
  .before(mw(log1, "app"))
  .mount("/", routes()
    .before(mw(log1, "mount"))
    .get("/x", handler(log1)))
let s1 =
  case app1.seal()
  of Ok(s): s
  of Err(e): raiseAssert($e)
let r1 = drive(s1, "/x")
eqInt(r1.pending.status, 200, "middleware run status")
eqInt(log1.items.len, 3, "three steps")
eqStr(log1.items[0], "app", "app middleware first")
eqStr(log1.items[1], "mount", "mount middleware second")
eqStr(log1.items[2], "handler", "handler last")

# A middleware that answers stops the chain.
var g2 = newGraph()
let log2 = Log(items: @[])
let app2 = stratus(g2)
  .mount("/", routes()
    .before(stopper(log2))
    .get("/x", handler(log2)))
let s2 =
  case app2.seal()
  of Ok(s): s
  of Err(e): raiseAssert($e)
let r2 = drive(s2, "/x")
eqInt(r2.pending.status, 403, "stopper status")
eqInt(log2.items.len, 1, "chain stopped")
eqStr(log2.items[0], "stop", "stopper recorded")

# A renderer mounted with render() applies to misses in that subtree.
var g3 = newGraph()
let app3 = stratus(g3)
  .mount("/internal", routes().render(faultText()).get("/health", handler(Log(items: @[]))))
let s3 =
  case app3.seal()
  of Ok(s): s
  of Err(e): raiseAssert($e)
let r3 = drive(s3, "/internal/nope")
eqStr(r3.pending.headers.get("content-type"), "text/plain; charset=utf-8", "mounted renderer")

finish()
