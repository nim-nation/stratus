import std/[syncio, assertions, strutils, json]
import std/http/httpmsg
import vessel
import stratus/http
import jot
import jot/dom
import ./harness

{.feature: "assumeSync".}

var g = newGraph()
let tags = newHttpTags()

proc mkReq(headers: seq[(string, string)]; path, query: string): Request =
  var hs = newSeq[Header]()
  var i = 0
  while i < headers.len:
    hs.add Header(name: headers[i][0], value: headers[i][1])
    inc i
  result = Request(meth: "GET", methodTag: TagId(0'u32), path: path,
                   query: query, headers: hs, body: "", peer: "")

proc drive(ia: Inertia; p: Page; headers: seq[(string, string)];
           path = "/home"; query = ""): Exchange =
  let x = newExchange(mkReq(headers, path, query), resolver(g), tags)
  respondPage(x, ia, p)
  result = x

let inertiaHeaders = @[("X-Inertia", "true"), ("X-Inertia-Version", "v1")]

let ia = inertia(version = "v1", title = "Nimony", shared = @[
  shared("auth", proc (x: Exchange; b: JsonBuilder) {.closure.} = b.put("ada")),
  sharedValue("app", "Nimony")
])

proc slow(b: JsonBuilder) = b.put("slow")

proc homePage(): Page =
  result = page("Home")
    .put("count", 2)
    .always("tenant", "acme")
    .optional("stats", 7)
    .deferred("extra", slow)
    .error("email", "is required")
    .errorIn("login", "password", "too short")
    .flash("success", "Saved")
    .merge("feed", @[1, 2], matchOn = "id")
    .once("countries", @["AR"])

block fullLoad:
  let x = drive(ia, homePage(), inertiaHeaders, "/home", "tab=1")
  eqInt(x.pending.status, 200, "full status")
  eqStr(x.pending.headers.get("X-Inertia"), "true", "full x-inertia")
  eqStr(x.pending.headers.get("Vary"), "X-Inertia", "full vary")
  check(x.pending.headers.get("Content-Type").contains("application/json"), "full content type")
  var doc = parseJson(x.pending.data)
  eqStr(doc{"component"}.getStr(), "Home", "full component")
  eqStr(doc{"url"}.getStr(), "/home?tab=1", "full url")
  eqStr(doc{"version"}.getStr(), "v1", "full version")

  let props = doc{"props"}
  eqInt(props{"count"}.getInt(), 2, "full count")
  eqStr(props{"tenant"}.getStr(), "acme", "full always")
  eqStr(props{"auth"}.getStr(), "ada", "full shared")
  eqStr(props{"app"}.getStr(), "Nimony", "full shared value")
  eqInt(props{"stats"}.getInt(), 0, "full optional absent")
  eqInt(props{"extra"}.getStr().len, 0, "full deferred absent")
  eqInt(props{"feed"}.len, 2, "full merge array")

  let errors = props{"errors"}
  eqStr(errors{"email"}.getStr(), "is required", "full flat error")
  eqStr(errors{"login"}{"password"}.getStr(), "too short", "full bag error")

  eqStr(doc{"flash"}{"success"}.getStr(), "Saved", "full flash")
  eqInt(doc{"deferredProps"}{"default"}.len, 1, "full deferred group")
  eqStr(elem(doc{"deferredProps"}{"default"}, 0).getStr(), "extra", "full deferred name")
  eqInt(doc{"mergeProps"}.len, 1, "full merge metadata")
  eqStr(elem(doc{"mergeProps"}, 0).getStr(), "feed", "full merge name")
  eqStr(elem(doc{"matchPropsOn"}, 0).getStr(), "feed.id", "full match path")
  eqStr(doc{"onceProps"}{"countries"}{"prop"}.getStr(), "countries", "full once prop")
  eqInt(doc{"rescuedProps"}.len, 0, "full rescued empty")

block partialOnly:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Home")
  headers.add ("X-Inertia-Partial-Data", "stats")
  let x = drive(ia, homePage(), headers)
  var doc = parseJson(x.pending.data)
  let props = doc{"props"}
  eqInt(props{"stats"}.getInt(), 7, "partial optional included")
  eqInt(props{"count"}.getInt(), 0, "partial count absent")
  eqStr(props{"tenant"}.getStr(), "acme", "partial always survives")
  check(props{"errors"}.kind == JObject, "partial errors present")

block partialDeferred:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Home")
  headers.add ("X-Inertia-Partial-Data", "extra")
  let x = drive(ia, homePage(), headers)
  var doc = parseJson(x.pending.data)
  eqStr(doc{"props"}{"extra"}.getStr(), "slow", "deferred served when asked")
  eqInt(doc{"deferredProps"}.len, 0, "deferred metadata empty when served")

block partialExcept:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Home")
  headers.add ("X-Inertia-Partial-Except", "count")
  let x = drive(ia, homePage(), headers)
  var doc = parseJson(x.pending.data)
  eqInt(doc{"props"}{"count"}.getInt(), 0, "except removes count")
  eqStr(doc{"props"}{"tenant"}.getStr(), "acme", "except keeps always")

block otherComponent:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Other")
  headers.add ("X-Inertia-Partial-Data", "stats")
  let x = drive(ia, homePage(), headers)
  var doc = parseJson(x.pending.data)
  eqInt(doc{"props"}{"count"}.getInt(), 2, "component mismatch is a full load")
  eqInt(doc{"props"}{"stats"}.getInt(), 0, "component mismatch keeps optional out")

block shadowShared:
  let x = drive(ia, page("Home").put("auth", "page"), inertiaHeaders)
  var doc = parseJson(x.pending.data)
  eqStr(doc{"props"}{"auth"}.getStr(), "page", "page prop shadows shared")
  eqStr(doc{"props"}{"app"}.getStr(), "Nimony", "other shared stays")

block onceSkipped:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Except-Once-Props", "countries")
  let x = drive(ia, homePage(), headers)
  var doc = parseJson(x.pending.data)
  eqInt(doc{"props"}{"countries"}.len, 0, "once prop skipped")
  eqInt(doc{"onceProps"}.len, 0, "once metadata skipped")

block customMetadata:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Home")
  headers.add ("X-Inertia-Partial-Data", "countries")
  let x = drive(ia, homePage(), headers)
  var doc = parseJson(x.pending.data)
  eqInt(doc{"props"}{"countries"}.len, 1, "once prop requested")
  eqInt(doc{"props"}{"count"}.getInt(), 0, "only once prop in partial")

block emptyComponent:
  let x = drive(ia, page(""), inertiaHeaders)
  eqInt(x.pending.status, 500, "empty component is internal")

block pageStatus:
  let x = newExchange(mkReq(inertiaHeaders, "/missing", ""), resolver(g), tags)
  respondPage(x, ia, page("Error").put("status", 404), status = 404)
  eqInt(x.pending.status, 404, "status json status")
  eqStr(x.pending.headers.get("X-Inertia"), "true", "status json page")
  var doc = parseJson(x.pending.data)
  eqStr(doc{"component"}.getStr(), "Error", "status json component")
  eqInt(doc{"props"}{"status"}.getInt(), 404, "status json prop")

  let h = newExchange(mkReq(@[], "/missing", ""), resolver(g), tags)
  respondPage(h, ia, page("Error"), status = 404)
  eqInt(h.pending.status, 404, "status html status")
  check(h.pending.headers.get("Content-Type").contains("text/html"),
        "status html content type")
  check(h.pending.data.contains("\"component\":\"Error\""),
        "status html page")

block noErrors:
  let x = drive(ia, page("Home").put("a", 1), inertiaHeaders)
  var doc = parseJson(x.pending.data)
  check(doc{"props"}{"errors"}.kind == JObject, "errors is an object")
  eqInt(doc{"props"}{"errors"}.len, 0, "errors empty")

finish()