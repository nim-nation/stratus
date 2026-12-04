import std/[syncio, assertions]
import std/result
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

proc apiH(x: Exchange) {.passive.} = x.respond(text("api"))
proc v1H(x: Exchange) {.passive.} = x.respond(text("v1"))
proc healthH(x: Exchange) {.passive.} = x.respond(text("ok"))

var g = newGraph()
let tags = newHttpTags()
let app = stratus(g)
  .mount("/api", routes()
    .render(problemJson())
    .mount("/v1", routes().get("/users", v1H))
    .get("/", apiH))
  .mount("/internal/", routes()
    .render(faultText())
    .get("/health", healthH))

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

eqStr(drive(sealed, "GET", "/api/v1/users").pending.data, "v1", "nested mount")
eqStr(drive(sealed, "GET", "/api").pending.data, "api", "mount root")
eqStr(drive(sealed, "GET", "/internal/health").pending.data, "ok", "trailing mount prefix")
eqInt(sealed.routeCount, 3, "route count")

# 404 uses the renderer of the subtree that owns the prefix.
let apiMiss = drive(sealed, "GET", "/api/nope")
eqInt(apiMiss.pending.status, 404, "api miss status")
eqStr(apiMiss.pending.headers.get("content-type"), "application/problem+json", "api miss type")

let intMiss = drive(sealed, "GET", "/internal/nope")
eqInt(intMiss.pending.status, 404, "internal miss status")
eqStr(intMiss.pending.headers.get("content-type"), "text/plain; charset=utf-8", "internal miss type")

finish()
