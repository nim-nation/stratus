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
let ia = inertia(version = "v1", title = "App")

proc home(x: Exchange) {.passive.} =
  x.respondPage(page("Home"))

proc postOk(x: Exchange) {.passive.} =
  x.respond(text("posted"))

proc never(x: Exchange) {.passive.} =
  x.respond(text("should not run"))

proc beforePage(x: Exchange) {.passive.} =
  x.respondPage(page("Before"))

let app = stratus(g)
  .around(inertiaMiddleware(ia))
  .mount("/", routes()
    .get("/home", home)
    .post("/submit", postOk))

proc sealOrDie(a: App): Sealed =
  case a.seal()
  of Ok(s): result = s
  of Err(e): raiseAssert("seal failed: " & $e)

let sealed = sealOrDie(app)

let inertiaHeaders = @[("X-Inertia", "true"), ("X-Inertia-Version", "v1")]

proc mkReq(headers: seq[(string, string)]; path: string; query = "";
           meth = "GET"): Request =
  var hs = newSeq[Header]()
  var i = 0
  while i < headers.len:
    hs.add Header(name: headers[i][0], value: headers[i][1])
    inc i
  result = Request(meth: meth, methodTag: TagId(0'u32), path: path,
                   query: query, headers: hs, body: "", peer: "")

proc drive(headers: seq[(string, string)]; path: string;
           query = ""; meth = "GET"): Exchange =
  let x = newExchange(mkReq(headers, path, query, meth), resolver(g).child(), tags)
  sealed.dispatch(x)
  result = x

proc renderPage(ia: Inertia; p: Page;
                headers: seq[(string, string)]): Exchange =
  let x = newExchange(mkReq(headers, "/home", ""), resolver(g).child(), tags)
  respondPage(x, ia, p)
  result = x

proc slow(b: JsonBuilder) = b.put("slow")

block prependAndDeepMerge:
  let p = page("Home")
    .prepend("newest", @[1, 2])
    .deepMerge("filters", %*{"a": 1})
  let x = renderPage(ia, p, inertiaHeaders)
  var doc = parseJson(x.pending.data)
  eqStr(elem(doc{"prependProps"}, 0).getStr(), "newest", "prepend metadata")
  eqStr(elem(doc{"deepMergeProps"}, 0).getStr(), "filters", "deep merge metadata")

block alwaysSurvivesPartialExcept:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Home")
  headers.add ("X-Inertia-Partial-Except", "count")
  let p = page("Home").put("count", 2).always("tenant", "acme")
  let x = renderPage(ia, p, headers)
  var doc = parseJson(x.pending.data)
  eqInt(doc{"props"}{"count"}.getInt(), 0, "put excluded")
  eqStr(doc{"props"}{"tenant"}.getStr(), "acme", "always survives except")

block optionalExcludedWhenExcept:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Home")
  headers.add ("X-Inertia-Partial-Data", "stats")
  headers.add ("X-Inertia-Partial-Except", "stats")
  let p = page("Home").optional("stats", 7)
  let x = renderPage(ia, p, headers)
  var doc = parseJson(x.pending.data)
  eqInt(doc{"props"}{"stats"}.getInt(), 0, "optional excluded by except")

block deferredNamedGroup:
  let p = page("Home").deferred("extra", slow, "slow")
  let x = renderPage(ia, p, inertiaHeaders)
  var doc = parseJson(x.pending.data)
  eqStr(elem(doc{"deferredProps"}{"slow"}, 0).getStr(), "extra",
        "named deferred group")
  eqInt(doc{"props"}{"extra"}.getStr().len, 0, "named deferred not computed")

block onceExpiresAt:
  let p = page("Home").once("countries", @["AR"], expiresAt = 1700)
  let x = renderPage(ia, p, inertiaHeaders)
  var doc = parseJson(x.pending.data)
  eqInt(doc{"onceProps"}{"countries"}{"expiresAt"}.getInt(), 1700,
        "once expiry metadata")

block withShared:
  let ia2 = inertia(version = "v1").withShared(@[sharedValue("app", "Nimony")])
  let x = renderPage(ia2, page("Home"), inertiaHeaders)
  var doc = parseJson(x.pending.data)
  eqStr(doc{"props"}{"app"}.getStr(), "Nimony", "withShared value")

block pageResponseDirect:
  let x = newExchange(mkReq(inertiaHeaders, "/missing", ""),
                      resolver(g).child(), tags)
  let r = pageResponse(ia, x, page("Error").put("status", 404), 404)
  eqInt(r.status, 404, "pageResponse status")
  eqStr(r.headers.get("X-Inertia"), "true", "pageResponse inertia header")
  check(r.data.contains("\"component\":\"Error\""), "pageResponse body")

block shellHtmlDirect:
  let x = newExchange(mkReq(@[], "/home", ""), resolver(g).child(), tags)
  let html = shellHtml(ia, x, page("Home").withTitle("T"), "{}")
  check(html.contains("<title>T</title>"), "shellHtml title")
  check(html.contains("data-page=\"app\""), "shellHtml page script")

block inertiaFaultsDirect:
  let x = newExchange(mkReq(inertiaHeaders, "/missing", ""),
                      resolver(g).child(), tags)
  let r = inertiaFaults(ia).render(x, notFound("thing"))
  eqInt(r.status, 404, "inertiaFaults status")
  check(r.data.contains("\"component\":\"Error\""), "inertiaFaults component")
  check(r.data.contains("\"detail\":\"thing\""), "inertiaFaults detail")

block customErrorComponent:
  var g2 = newGraph()
  let boom = inertia(version = "v1", title = "App", errorComponent = "Boom")
  proc broken(x: Exchange) {.passive.} =
    x.fail(notFound("nope"))
  let app2 = stratus(g2)
    .around(inertiaMiddleware(boom))
    .mount("/", routes().get("/broken", broken))
  let sealed2 = sealOrDie(app2)
  let x = newExchange(mkReq(inertiaHeaders, "/broken", ""),
                      resolver(g2).child(), tags)
  sealed2.dispatch(x)
  eqInt(x.pending.status, 404, "custom error status")
  check(x.pending.data.contains("\"component\":\"Boom\""),
        "custom error component")

block bindingAvailableInBefore:
  var g3 = newGraph()
  let app3 = stratus(g3)
    .around(inertiaMiddleware(ia))
    .before(beforePage)
    .mount("/", routes().get("/never", never))
  let sealed3 = sealOrDie(app3)
  let x = newExchange(mkReq(inertiaHeaders, "/never", ""),
                      resolver(g3).child(), tags)
  sealed3.dispatch(x)
  eqInt(x.pending.status, 200, "before page status")
  check(x.pending.data.contains("\"component\":\"Before\""),
        "before sees the adapter binding")

block postIsNotAStaleHandshake:
  let x = drive(@[("X-Inertia", "true"), ("X-Inertia-Version", "v0")],
                "/submit", "", "POST")
  eqInt(x.pending.status, 200, "POST with stale version is not 409")
  eqStr(x.pending.data, "posted", "POST reached the handler")

finish()