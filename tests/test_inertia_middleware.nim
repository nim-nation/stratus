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

proc redirect302(x: Exchange) {.passive.} =
  x.respond(redirect("/home", 302))

proc external(x: Exchange) {.passive.} =
  x.respond(redirect("https://example.com/login"))

proc fragment(x: Exchange) {.passive.} =
  x.respond(redirect("/home#section"))

proc blank(x: Exchange) {.passive.} =
  x.respond(empty(200))

# App-wide middleware, not a mount at "/": an unmatched path runs the owning
# subtree's fallback, and the app root is the subtree that owns everything.
let app = stratus(g)
  .around(inertiaMiddleware(ia))
  .mount("/", routes()
    .get("/home", home)
    .get("/plain", plain)
    .put("/redirect302", redirect302)
    .get("/external", external)
    .get("/fragment", fragment)
    .get("/blank", blank))

let sealed =
  case app.seal()
  of Ok(s): s
  of Err(e): raiseAssert("seal failed: " & $e)

proc mkReq(headers: seq[(string, string)]; path, query: string;
           meth = "GET"): Request =
  var hs = newSeq[Header]()
  var i = 0
  while i < headers.len:
    hs.add Header(name: headers[i][0], value: headers[i][1])
    inc i
  result = Request(meth: meth, methodTag: TagId(0'u32), path: path,
                   query: query, headers: hs, body: "", peer: "")

proc drive(headers: seq[(string, string)]; path, query = "";
           meth = "GET"): Exchange =
  let x = newExchange(mkReq(headers, path, query, meth), resolver(g).child(), tags)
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


block putRedirectBecomes303:
  let x = drive(@[("X-Inertia", "true"), ("X-Inertia-Version", "v1")],
                "/redirect302", "", "PUT")
  eqInt(x.pending.status, 303, "302 after PUT becomes 303")
  eqStr(x.pending.headers.get("Location"), "/home", "redirect location kept")

block externalRedirectBecomesLocation:
  let x = drive(@[("X-Inertia", "true"), ("X-Inertia-Version", "v1")],
                "/external")
  eqInt(x.pending.status, 409, "external redirect is a location response")
  eqStr(x.pending.headers.get("X-Inertia-Location"),
        "https://example.com/login", "external location header")
  eqStr(x.pending.headers.get("Location"), "", "original Location removed")

block fragmentRedirectBecomesInertiaRedirect:
  let x = drive(@[("X-Inertia", "true"), ("X-Inertia-Version", "v1")],
                "/fragment")
  eqInt(x.pending.status, 409, "fragment redirect is a 409")
  eqStr(x.pending.headers.get("X-Inertia-Redirect"), "/home#section",
        "fragment redirect header")
  eqStr(x.pending.headers.get("Location"), "", "fragment Location removed")

block prefetchKeepsFragmentRedirect:
  let x = drive(@[("X-Inertia", "true"), ("X-Inertia-Version", "v1"),
                  ("Purpose", "prefetch")], "/fragment")
  eqInt(x.pending.status, 303, "prefetch keeps the redirect")
  eqStr(x.pending.headers.get("Location"), "/home#section",
        "prefetch keeps the fragment")

block emptyResponseRedirectsBack:
  let x = drive(@[("X-Inertia", "true"), ("X-Inertia-Version", "v1"),
                  ("Referer", "http://localhost/home?tab=1")], "/blank")
  eqInt(x.pending.status, 303, "empty 200 becomes 303")
  eqStr(x.pending.headers.get("Location"), "/home?tab=1", "referer path")

block staleVersionHeader:
  let x = drive(@[("X-Inertia", "true"), ("X-Inertia-Version", "v0")], "/home")
  eqStr(x.pending.headers.get("X-Inertia-Version"), "v1",
        "stale response carries the current version")
finish()
