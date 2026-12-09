import std/[syncio, assertions, strutils, result]
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

var g = newGraph()
let tags = newHttpTags()

proc getH(x: Exchange) {.passive.} = x.respond(text("get"))
proc headH(x: Exchange) {.passive.} = x.respond(text("head"))
proc userH(x: Exchange) {.passive.} = x.respond(text(x.pathParam("id")))

let app = stratus(g).mount("/", routes()
  .get("/page", getH)
  .get("/exact", getH)
  .route("HEAD", "/exact").handle(headH)
  .route("HEAD", "/tagged").handle(headH)
  .get("/u/:id", userH))

let sealed = case app.seal()
  of Ok(s): s
  of Err(e): raiseAssert("seal: " & $e)

proc drive(path: string; meth: string; mt: TagId): Exchange =
  let req = Request(meth: meth, methodTag: mt, path: path, query: "",
                    headers: newSeq[Header](), body: "", peer: "")
  let x = newExchange(req, resolver(g), tags)
  sealed.dispatch(x)
  result = x

# The wire representation: meth is empty, the tag carries HEAD.
let wire = drive("/page", "", tag(mHead))
eqInt(wire.pending.status, 200, "HEAD falls back to the GET route")
eqStr(wire.pending.data, "get", "HEAD ran the GET handler")

# An explicit HEAD route wins over the GET fallback.
eqStr(drive("/exact", "", tag(mHead)).pending.data, "head", "exact HEAD wins")
eqStr(drive("/tagged", "", tag(mHead)).pending.data, "head", "string HEAD route")
eqStr(drive("/exact", "GET", TagId(0'u32)).pending.data, "get", "GET unaffected")

# Path params still bind on the fallback.
eqStr(drive("/u/7", "", tag(mHead)).pending.data, "7", "HEAD binds :id")

# The test representation (string method, zero tag) behaves the same.
eqStr(drive("/page", "HEAD", TagId(0'u32)).pending.data, "get", "string HEAD")
eqStr(drive("/exact", "HEAD", TagId(0'u32)).pending.data, "head", "string exact")

# No route, no fallback.
eqInt(drive("/missing", "", tag(mHead)).pending.status, 404, "HEAD unknown is 404")

finish()