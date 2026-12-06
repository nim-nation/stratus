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
  eqStr(doc{"onceProps"}{"countries"}{"prop"}.getStr(), "countries",
        "once metadata survives the skip")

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


block sharedPartial:
  ## Shared props are normal props on a partial reload. The client already
  ## has them; only the requested one travels. The sharedProps metadata
  ## still lists every shared name.
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Home")
  headers.add ("X-Inertia-Partial-Data", "stats")
  let x = drive(ia, homePage(), headers)
  var doc = parseJson(x.pending.data)
  check(kind(doc{"props"}{"auth"}) == JNull, "shared auth omitted on partial")
  check(kind(doc{"props"}{"app"}) == JNull, "shared app omitted on partial")
  eqInt(doc{"sharedProps"}.len, 2, "shared metadata keeps every name")
  eqStr(elem(doc{"sharedProps"}, 0).getStr(), "auth", "shared name order")
  eqStr(elem(doc{"sharedProps"}, 1).getStr(), "app", "shared name order 2")

block sharedAlwaysPartial:
  let ia2 = inertia(version = "v1", shared = @[
    sharedAlwaysValue("tenant", "acme")])
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Home")
  headers.add ("X-Inertia-Partial-Data", "count")
  let x = drive(ia2, page("Home").put("count", 2), headers)
  var doc = parseJson(x.pending.data)
  eqStr(doc{"props"}{"tenant"}.getStr(), "acme", "sharedAlways survives partial")
  eqInt(doc{"props"}{"count"}.getInt(), 2, "requested prop included")

block alwaysSurvivesExcept:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Home")
  headers.add ("X-Inertia-Partial-Except", "tenant")
  let x = drive(ia, page("Home").always("tenant", "acme"), headers)
  var doc = parseJson(x.pending.data)
  eqStr(doc{"props"}{"tenant"}.getStr(), "acme", "always ignores except")

block errorBag:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Error-Bag", "login")
  let x = drive(ia, page("Home").error("email", "is required"), headers)
  var doc = parseJson(x.pending.data)
  eqStr(doc{"props"}{"errors"}{"login"}{"email"}.getStr(), "is required",
        "default errors nest under the requested bag")
  check(kind(doc{"props"}{"errors"}{"email"}) == JNull,
        "no flat email under a bag")

block resetMerge:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Home")
  headers.add ("X-Inertia-Partial-Data", "feed")
  headers.add ("X-Inertia-Reset", "feed")
  let x = drive(ia, page("Home").merge("feed", @[1], matchOn = "id"), headers)
  var doc = parseJson(x.pending.data)
  eqInt(doc{"props"}{"feed"}.len, 1, "reset prop still included")
  eqInt(doc{"mergeProps"}.len, 0, "reset suppresses merge metadata")
  eqInt(doc{"matchPropsOn"}.len, 0, "reset suppresses match metadata")

block scrollIntent:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Home")
  headers.add ("X-Inertia-Partial-Data", "feed")
  headers.add ("X-Inertia-Infinite-Scroll-Merge-Intent", "prepend")
  let x = drive(ia, page("Home").merge("feed", @[1]), headers)
  var doc = parseJson(x.pending.data)
  eqInt(doc{"mergeProps"}.len, 0, "prepend intent leaves mergeProps empty")
  eqStr(elem(doc{"prependProps"}, 0).getStr(), "feed", "prepend intent lists prop")

block dotProps:
  let x = drive(ia, page("Home").put("user.name", "Ada").put("user.role", "admin"),
                inertiaHeaders)
  var doc = parseJson(x.pending.data)
  eqStr(doc{"props"}{"user"}{"name"}.getStr(), "Ada", "dot prop nested")
  eqStr(doc{"props"}{"user"}{"role"}.getStr(), "admin", "dot prop merged")

proc slowFeed(b: JsonBuilder) = b.put(@[1, 2])

block deferredMergeMetadata:
  let p = page("Home").deferredMerge("feed", slowFeed, matchOn = "id")
  let x = drive(ia, p, inertiaHeaders)
  var doc = parseJson(x.pending.data)
  check(kind(doc{"props"}{"feed"}) == JNull, "deferred merge not computed")
  eqStr(elem(doc{"deferredProps"}{"default"}, 0).getStr(), "feed",
        "deferred group announced")
  eqStr(elem(doc{"mergeProps"}, 0).getStr(), "feed",
        "merge metadata announced before the value arrives")
  eqStr(elem(doc{"matchPropsOn"}, 0).getStr(), "feed.id",
        "match metadata announced before the value arrives")

block onceCustomKeyAndFresh:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Except-Once-Props", "geo")
  let x = drive(ia, page("Home").once("countries", @["AR"], key = "geo"), headers)
  var doc = parseJson(x.pending.data)
  check(kind(doc{"props"}{"countries"}) == JNull, "custom once key skipped")
  eqStr(doc{"onceProps"}{"geo"}{"prop"}.getStr(), "countries",
        "custom once key metadata")

  var freshHeaders = inertiaHeaders
  freshHeaders.add ("X-Inertia-Except-Once-Props", "geo")
  let y = drive(ia, page("Home").once("countries", @["AR"], key = "geo",
                                     fresh = true), freshHeaders)
  var freshDoc = parseJson(y.pending.data)
  eqInt(freshDoc{"props"}{"countries"}.len, 1, "fresh once prop included")

block onceExplicitPartial:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Home")
  headers.add ("X-Inertia-Partial-Data", "countries")
  headers.add ("X-Inertia-Except-Once-Props", "countries")
  let x = drive(ia, page("Home").once("countries", @["AR"]), headers)
  var doc = parseJson(x.pending.data)
  eqInt(doc{"props"}{"countries"}.len, 1, "explicit partial overrides once cache")

block historyFlags:
  let p = page("Home").withClearHistory().withEncryptHistory()
    .withPreserveFragment().withPreserveBigIntegers()
  let x = drive(ia, p, inertiaHeaders)
  var doc = parseJson(x.pending.data)
  check(doc{"clearHistory"}.getBool(), "clearHistory flag")
  check(doc{"encryptHistory"}.getBool(), "encryptHistory flag")
  check(doc{"preserveFragment"}.getBool(), "preserveFragment flag")
  check(doc{"preserveBigIntegers"}.getBool(), "preserveBigIntegers flag")

block bigIntegers:
  let bigIa = inertia(version = "v1", preserveBigIntegers = true)
  let x = drive(bigIa, page("Home").put("n", 9_007_199_254_740_993), inertiaHeaders)
  var doc = parseJson(x.pending.data)
  eqStr(doc{"props"}{"n"}{"$bigint"}.getStr(), "9007199254740993",
        "unsafe integer becomes a bigint object")
  check(doc{"preserveBigIntegers"}.getBool(), "bigint flag announced")

  let nested = drive(bigIa, page("Home")
    .put("nested", %*{"a": @[9_007_199_254_740_993]}), inertiaHeaders)
  var nestedDoc = parseJson(nested.pending.data)
  eqStr(elem(nestedDoc{"props"}{"nested"}{"a"}, 0){"$bigint"}.getStr(),
        "9007199254740993", "nested bigint")

block liveMetadata:
  let p = page("Chat").live("messages", @["hello"],
    listeners = @[liveListener(livePublic("chat.1"), @["message.created"])],
    throttle = 1000)
  let x = drive(ia, p, inertiaHeaders)
  var doc = parseJson(x.pending.data)
  let live = doc{"liveProps"}{"messages"}
  eqInt(live{"listeners"}.len, 1, "one live listener")
  let first = elem(live{"listeners"}, 0)
  eqStr(first{"channel"}{"type"}.getStr(), "public", "channel type")
  eqStr(first{"channel"}{"name"}.getStr(), "chat.1", "channel name")
  eqStr(elem(first{"events"}, 0).getStr(), "message.created", "listener event")
  eqInt(live{"throttle"}.getInt(), 1000, "live throttle")

block scrollMetadata:
  let p = page("Users").scroll("users", %*{"data": @[1, 2]},
    scrollMeta("page", 2, 1, 3), matchOn = "id")
  let x = drive(ia, p, inertiaHeaders)
  var doc = parseJson(x.pending.data)
  let scroll = doc{"scrollProps"}{"users"}
  eqStr(scroll{"pageName"}.getStr(), "page", "scroll pageName")
  eqInt(scroll{"currentPage"}.getInt(), 2, "scroll current")
  eqInt(scroll{"previousPage"}.getInt(), 1, "scroll previous")
  eqInt(scroll{"nextPage"}.getInt(), 3, "scroll next")
  eqStr(elem(doc{"mergeProps"}, 0).getStr(), "users.data", "scroll merge path")
  eqStr(elem(doc{"matchPropsOn"}, 0).getStr(), "users.data.id",
        "scroll match path")

block providers:
  var custom = inertia(version = "v1", title = "App")
  custom.flashProvider = proc (x: Exchange; b: JsonBuilder) {.closure.} =
    b.field("fromSession"):
      b.put("yes")
  custom.errorsProvider = proc (x: Exchange): seq[ErrorEntry] {.closure.} =
    result = @[ErrorEntry(bag: "", field: "email", message: "session says no")]
  custom.historyProvider = proc (x: Exchange; p: Page) {.closure.} =
    p.clearHistory = true
    p.preserveFragment = true
  let x = drive(custom, page("Home"), inertiaHeaders)
  var doc = parseJson(x.pending.data)
  eqStr(doc{"flash"}{"fromSession"}.getStr(), "yes", "flash provider")
  eqStr(doc{"props"}{"errors"}{"email"}.getStr(), "session says no",
        "errors provider")
  check(doc{"clearHistory"}.getBool(), "history provider clear")
  check(doc{"preserveFragment"}.getBool(), "history provider fragment")

block sharedAlwaysDynamic:
  let ia2 = inertia(version = "v1", shared = @[
    sharedAlways("flag", proc (x: Exchange; b: JsonBuilder) {.closure.} =
      b.put("on"))])
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Home")
  headers.add ("X-Inertia-Partial-Data", "count")
  let x = drive(ia2, page("Home").put("count", 1), headers)
  var doc = parseJson(x.pending.data)
  eqStr(doc{"props"}{"flag"}.getStr(), "on", "sharedAlways writer")

block dotPropsPartial:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Home")
  headers.add ("X-Inertia-Partial-Data", "user.name")
  let x = drive(ia, page("Home")
    .put("user.name", "Ada")
    .put("user.role", "admin")
    .put("count", 1), headers)
  var doc = parseJson(x.pending.data)
  eqStr(doc{"props"}{"user"}{"name"}.getStr(), "Ada", "nested only keeps name")
  check(kind(doc{"props"}{"user"}{"role"}) == JNull, "nested only drops role")
  check(kind(doc{"props"}{"count"}) == JNull, "nested only drops sibling")

  var exHeaders = inertiaHeaders
  exHeaders.add ("X-Inertia-Partial-Component", "Home")
  exHeaders.add ("X-Inertia-Partial-Except", "user.name")
  let y = drive(ia, page("Home")
    .put("user.name", "Ada")
    .put("user.role", "admin"), exHeaders)
  var exDoc = parseJson(y.pending.data)
  check(kind(exDoc{"props"}{"user"}{"name"}) == JNull, "nested except drops name")
  eqStr(exDoc{"props"}{"user"}{"role"}.getStr(), "admin",
        "nested except keeps role")

block scrollReset:
  var headers = inertiaHeaders
  headers.add ("X-Inertia-Partial-Component", "Users")
  headers.add ("X-Inertia-Partial-Data", "users")
  headers.add ("X-Inertia-Reset", "users")
  let x = drive(ia, page("Users").scroll("users", %*{"data": @[1]},
    scrollMeta("page", 2, 1, 3)), headers)
  var doc = parseJson(x.pending.data)
  check(doc{"scrollProps"}{"users"}{"reset"}.getBool(), "scroll reset flag")
  eqInt(doc{"mergeProps"}.len, 0, "scroll reset suppresses merge")

block scrollEdges:
  let x = drive(ia, page("Users").scroll("users", %*{"data": @[1]},
    scrollMeta("page", 1, -1, -1)), inertiaHeaders)
  var doc = parseJson(x.pending.data)
  let scroll = doc{"scrollProps"}{"users"}
  eqInt(scroll{"currentPage"}.getInt(), 1, "scroll edge current")
  check(kind(scroll{"previousPage"}) == JNull, "scroll edge previous null")
  check(kind(scroll{"nextPage"}) == JNull, "scroll edge next null")
finish()
