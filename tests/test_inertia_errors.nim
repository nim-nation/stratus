## Error pages under inertiaMiddleware: a fault becomes the app's Error page
## with the real status, in both representations, and a subtree that mounted
## its own renderer keeps it.

import std/[syncio, assertions, strutils, json]
import std/http/httpmsg
import std/result
import vessel
import stratus/http
import jot
import jot/dom
import ./harness

{.feature: "assumeSync".}

var g = newGraph()
let tags = newHttpTags()

let ia = inertia(version = "v1", title = "App",
                 shared = @[sharedValue("app", "Demo")])

proc home(x: Exchange) {.passive.} =
  x.respondPage(page("Home"))

proc missingUser(x: Exchange) {.passive.} =
  x.fail(notFound("user 99"))

proc denied(x: Exchange) {.passive.} =
  x.fail(forbidden("admins only"))

proc broken(x: Exchange) {.passive.} =
  x.fail(internal("db exploded: secret"))

proc apiBoom(x: Exchange) {.passive.} =
  x.fail(notFound("api thing"))

proc apiInternal(x: Exchange) {.passive.} =
  x.fail(internal("api secret trace"))

let app = stratus(g)
  .around(inertiaMiddleware(ia))
  .mount("/", routes()
    .get("/home", home)
    .get("/users/99", missingUser)
    .get("/admin", denied)
    .get("/broken", broken))
  .mount("/api", routes()
    .render(problemJson())
    .get("/boom", apiBoom)
    .get("/internal", apiInternal))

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

proc drive(headers: seq[(string, string)]; path: string;
           query = ""): Exchange =
  let x = newExchange(mkReq(headers, path, query), resolver(g).child(), tags)
  sealed.answer(x)
  result = x

let inertiaHeaders = @[("X-Inertia", "true"), ("X-Inertia-Version", "v1")]

block missingRoute:
  let x = drive(inertiaHeaders, "/nope")
  eqInt(x.pending.status, 404, "missing route status")
  eqStr(x.pending.headers.get("X-Inertia"), "true", "missing route is a page")
  eqStr(x.pending.headers.get("Vary"), "X-Inertia", "missing route vary")
  check(x.pending.headers.get("Content-Type").contains("application/json"),
        "missing route json")
  var doc = parseJson(x.pending.data)
  eqStr(doc{"component"}.getStr(), "Error", "missing route component")
  eqInt(doc{"props"}{"status"}.getInt(), 404, "missing route page status")
  eqStr(doc{"props"}{"message"}.getStr(), "Not Found", "missing route message")
  eqStr(doc{"props"}{"detail"}.getStr(), "GET /nope", "missing route detail")
  eqStr(doc{"props"}{"app"}.getStr(), "Demo", "error page keeps shared props")

block handlerNotFound:
  let x = drive(inertiaHeaders, "/users/99")
  eqInt(x.pending.status, 404, "handler 404 status")
  eqStr(x.pending.headers.get("X-Inertia"), "true", "handler 404 is a page")
  var doc = parseJson(x.pending.data)
  eqStr(doc{"component"}.getStr(), "Error", "handler 404 component")
  eqStr(doc{"props"}{"detail"}.getStr(), "user 99", "handler 404 detail")

block forbiddenFault:
  let x = drive(inertiaHeaders, "/admin")
  eqInt(x.pending.status, 403, "forbidden status")
  eqStr(x.pending.headers.get("X-Inertia"), "true", "forbidden is a page")
  var doc = parseJson(x.pending.data)
  eqStr(doc{"props"}{"detail"}.getStr(), "admins only", "forbidden detail")

block internalFault:
  let x = drive(inertiaHeaders, "/broken")
  eqInt(x.pending.status, 500, "internal status")
  eqStr(x.pending.headers.get("X-Inertia"), "true", "internal is a page")
  check(not x.pending.data.contains("db exploded"), "internal hides the trace")
  check(not x.pending.data.contains("secret"), "internal hides the detail")
  var doc = parseJson(x.pending.data)
  eqStr(doc{"component"}.getStr(), "Error", "internal component")
  eqInt(doc{"props"}{"status"}.getInt(), 500, "internal page status")
  eqStr(doc{"props"}{"message"}.getStr(), "Internal Server Error",
        "internal message")

block htmlError:
  let x = drive(@[], "/nope")
  eqInt(x.pending.status, 404, "html error status")
  eqStr(x.pending.headers.get("X-Inertia"), "", "html error is not a page")
  check(x.pending.headers.get("Content-Type").contains("text/html"),
        "html error content type")
  check(x.pending.data.contains("<script data-page=\"app\""), "html shell")
  check(x.pending.data.contains("\"component\":\"Error\""), "html error page")
  check(x.pending.data.contains("<title>App</title>"), "html error title")

block inheritedRendererBeatsInertiaBridge:
  # rendererSet travels down the subtree: an explicit app renderer wins over
  # the Inertia bridge even in a nested group.
  let app3 = stratus(g)
    .around(inertiaMiddleware(ia))
    .render(faultText())
    .mount(group("/text").get("/missing", missingUser))
  let s3 =
    case app3.seal()
    of Ok(s): s
    of Err(e): raiseAssert("seal failed: " & $e)
  let x = newExchange(mkReq(inertiaHeaders, "/text/missing", ""),
                      resolver(g).child(), tags)
  s3.answer(x)
  eqInt(x.pending.status, 404, "inherited renderer status")
  check(x.pending.headers.get("Content-Type").contains("text/plain"),
        "inherited renderer beats inertia")
  eqStr(x.pending.headers.get("X-Inertia"), "", "inherited renderer not a page")

block apiSubtreeKeepsItsRenderer:
  let x = drive(inertiaHeaders, "/api/boom")
  eqInt(x.pending.status, 404, "api status")
  eqStr(x.pending.headers.get("X-Inertia"), "", "api is not a page")
  check(x.pending.headers.get("Content-Type").contains("application/problem+json"),
        "api keeps problem json")
  check(x.pending.data.contains("api thing"), "api detail")

block apiMissingRouteKeepsItsRenderer:
  let x = drive(inertiaHeaders, "/api/nope")
  eqInt(x.pending.status, 404, "api miss status")
  eqStr(x.pending.headers.get("X-Inertia"), "", "api miss is not a page")
  check(x.pending.headers.get("Content-Type").contains("application/problem+json"),
        "api miss keeps problem json")

block apiInternalHidesTrace:
  let x = drive(inertiaHeaders, "/api/internal")
  eqInt(x.pending.status, 500, "api internal status")
  check(x.pending.headers.get("Content-Type").contains("application/problem+json"),
        "api internal is problem json")
  check(not x.pending.data.contains("api secret trace"),
        "api internal hides the trace")
  check(not x.pending.data.contains("\"detail\""),
        "api internal omits the detail field")

block staleVersionIsNotAnErrorPage:
  let x = drive(@[("X-Inertia", "true"), ("X-Inertia-Version", "v0")], "/home")
  eqInt(x.pending.status, 409, "stale status")
  eqStr(x.pending.headers.get("X-Inertia-Location"), "/home", "stale location")
  eqStr(x.pending.headers.get("X-Inertia"), "", "stale is not a page")

block bridgeCanBeDisabled:
  let plain = inertia(version = "v1", errorComponent = "")
  let app2 = stratus(g)
    .around(inertiaMiddleware(plain))
    .mount("/", routes().get("/home", home).get("/broken", broken))
  let s2 =
    case app2.seal()
    of Ok(s): s
    of Err(e): raiseAssert("seal failed: " & $e)
  let x = newExchange(mkReq(inertiaHeaders, "/nope", ""), resolver(g).child(), tags)
  s2.answer(x)
  eqInt(x.pending.status, 404, "disabled bridge status")
  check(x.pending.headers.get("Content-Type").contains("application/problem+json"),
        "disabled bridge keeps problem json")
  eqStr(x.pending.headers.get("X-Inertia"), "", "disabled bridge is not a page")

block disabledBridgeStillHidesInternalTrace:
  let plain = inertia(version = "v1", errorComponent = "")
  let app2 = stratus(g)
    .around(inertiaMiddleware(plain))
    .mount("/", routes().get("/broken", broken))
  let s2 =
    case app2.seal()
    of Ok(s): s
    of Err(e): raiseAssert("seal failed: " & $e)
  let x = newExchange(mkReq(inertiaHeaders, "/broken", ""), resolver(g).child(), tags)
  s2.answer(x)
  eqInt(x.pending.status, 500, "disabled bridge internal status")
  check(x.pending.headers.get("Content-Type").contains("application/problem+json"),
        "disabled bridge internal type")
  check(not x.pending.data.contains("db exploded"), "disabled bridge hides the trace")
  check(not x.pending.data.contains("\"detail\""), "disabled bridge omits detail")

finish()