import std/[syncio, assertions, strutils]
import std/http/httpmsg
import std/result
import vessel
import stratus/http
import jot
import ./harness

{.feature: "assumeSync".}

var checks = 0
var g = newGraph()
let tags = newHttpTags()
let ia = inertia(version = "v1", title = "App")

proc home(x: Exchange) {.passive.} =
  # The middleware bound the adapter; the handler only names the page.
  respondPage(x, page("Home").put("count", 1))

proc plain(x: Exchange) {.passive.} =
  x.respond(text("plain"))

# App-wide middleware, not a mount at "/": an unmatched path runs the owning
# subtree's fallback, and the app root is the subtree that owns everything.
let app = stratus(g)
  .around(inertiaMiddleware(ia))
  .mount("/", routes()
    .get("/home", home)
    .get("/plain", plain))

let sealed =
  case app.seal()
  of Ok(s): s
  of Err(e): raiseAssert("seal failed: " & $e)

proc mkReq(headers: seq[(string, string)]; path, query: string): Request =
  var hs = newSeq[Header]()
  var i = 0
  while i < headers.len:
    hs.add Header(name: headers[i][0], value: headers[i][1])
    inc i
  result = Request(meth: "GET", methodTag: TagId(0'u32), path: path,
                   query: query, headers: hs, body: "", peer: "")

proc drive(headers: seq[(string, string)]; path, query = ""): Exchange =
  let x = newExchange(mkReq(headers, path, query), resolver(g).child(), tags)
  sealed.dispatch(x)
  result = x

block firstPaint:
  let x = drive(@[], "/home")
  eqInt(x.pending.status, 200, "first paint status")
  check(x.pending.data.contains("data-page=\"app\""), "first paint shell")
  eqStr(x.pending.headers.get("Vary"), "X-Inertia", "first paint vary")

block versionMatch:
  let x = drive(@[("X-Inertia", "true"), ("X-Inertia-Version", "v1")], "/home")
  eqInt(x.pending.status, 200, "matching version status")
  eqStr(x.pending.headers.get("X-Inertia"), "true", "matching version json")
  check(x.pending.data.contains("\"component\":\"Home\""), "matching version page")

block versionStale:
  let x = drive(@[("X-Inertia", "true"), ("X-Inertia-Version", "v0")],
                "/home", "tab=2")
  eqInt(x.pending.status, 409, "stale version status")
  eqStr(x.pending.headers.get("X-Inertia-Location"), "/home?tab=2", "stale location")
  eqStr(x.pending.headers.get("Vary"), "X-Inertia", "stale vary")
  eqInt(x.pending.headers.get("X-Inertia").len, 0, "stale is not a page")

block versionMissing:
  let x = drive(@[("X-Inertia", "true")], "/home")
  eqInt(x.pending.status, 409, "missing version is stale")

block plainRoute:
  let x = drive(@[("X-Inertia", "true"), ("X-Inertia-Version", "v1")], "/plain")
  eqInt(x.pending.status, 200, "plain status")
  eqStr(x.pending.data, "plain", "plain body")
  eqStr(x.pending.headers.get("Vary"), "X-Inertia", "plain vary")

block missingRoute:
  let x = drive(@[("X-Inertia", "true"), ("X-Inertia-Version", "v1")], "/nope")
  eqInt(x.pending.status, 404, "missing route status")
  eqStr(x.pending.headers.get("Vary"), "X-Inertia", "missing route vary")
  eqStr(x.pending.headers.get("X-Inertia"), "true", "missing route is a page")
  check(x.pending.data.contains("\"component\":\"Error\""),
        "missing route renders the error component")

block noVersionConfigured:
  let free = inertia(title = "App")
  eqStr(free.version, "", "version disabled")

block errorComponent:
  let plain = inertia(title = "App")
  eqStr(plain.errorComponent, "Error", "error component default")
  let custom = inertia(title = "App").withErrorPage("Boom")
  eqStr(custom.errorComponent, "Boom", "error component replaced")

finish()