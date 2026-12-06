import std/[syncio, assertions, strutils]
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

var g = newGraph()
let tags = newHttpTags()

proc req(headers: seq[(string, string)]; path = "/users"; query = ""): Request =
  var hs = newSeq[Header]()
  var i = 0
  while i < headers.len:
    hs.add Header(name: headers[i][0], value: headers[i][1])
    inc i
  result = Request(meth: "GET", methodTag: TagId(0'u32), path: path,
                   query: query, headers: hs, body: "", peer: "")

block splitList:
  eqInt(splitList("").len, 0, "empty list")
  eqInt(splitList("a, , b,,").len, 2, "list trims and drops empties")
  eqStr(splitList("a, , b,,")[1], "b", "list keeps order")

block detection:
  let plain = newExchange(req(@[]), resolver(g), tags)
  eqBool(isInertia(plain), false, "plain request is not inertia")
  let visit = newExchange(req(@[("X-Inertia", "true")]), resolver(g), tags)
  eqBool(isInertia(visit), true, "x-inertia true")
  let upper = newExchange(req(@[("x-inertia", "TRUE")]), resolver(g), tags)
  eqBool(isInertia(upper), true, "case insensitive")

block headers:
  let x = newExchange(req(@[
    ("X-Inertia", "true"),
    ("X-Inertia-Version", "v2"),
    ("X-Inertia-Partial-Component", "Users/Index"),
    ("X-Inertia-Partial-Data", "users, stats,,"),
    ("X-Inertia-Partial-Except", "secret"),
    ("X-Inertia-Reset", "feed"),
    ("X-Inertia-Except-Once-Props", "countries")
  ]), resolver(g), tags)
  let info = requestInfo(x)
  eqBool(info.isInertia, true, "info inertia")
  eqStr(info.version, "v2", "info version")
  eqStr(info.component, "Users/Index", "info component")
  eqInt(info.only.len, 2, "only list")
  eqStr(info.only[1], "stats", "only trimmed")
  eqInt(info.exceptData.len, 1, "except list")
  eqInt(info.reset.len, 1, "reset list")
  eqInt(info.exceptOnce.len, 1, "once list")

block urls:
  let bare = newExchange(req(@[], "/users"), resolver(g), tags)
  eqStr(currentUrl(bare), "/users", "bare url")
  let q = newExchange(req(@[], "/users", "page=2&q=ada"), resolver(g), tags)
  eqStr(currentUrl(q), "/users?page=2&q=ada", "url with query")
  eqStr(currentUrl(q, "/override"), "/override", "url override")

block vary:
  var r = empty()
  addVary(r)
  eqStr(r.headers.get("Vary"), "X-Inertia", "vary added")
  var r2 = empty()
  r2.headers.setHeader("Vary", "Accept-Encoding")
  addVary(r2)
  eqStr(r2.headers.get("Vary"), "Accept-Encoding, X-Inertia", "vary appended")
  var r3 = empty()
  r3.headers.setHeader("Vary", "x-inertia")
  addVary(r3)
  eqStr(r3.headers.get("Vary"), "x-inertia", "vary not duplicated")

block location:
  let r = inertiaLocation("/login")
  eqInt(r.status, 409, "location status")
  eqStr(r.headers.get("X-Inertia-Location"), "/login", "location header")


block presenceIsTheSignal:
  ## The official adapters treat the header's presence as the signal, not
  ## the word "true".
  let v = newExchange(req(@[("X-Inertia", "1")]), resolver(g), tags)
  eqBool(isInertia(v), true, "x-inertia 1 is a visit")
  let e = newExchange(req(@[("X-Inertia", "")]), resolver(g), tags)
  eqBool(isInertia(e), true, "empty x-inertia is a visit")
  let n = newExchange(req(@[]), resolver(g), tags)
  eqBool(isInertia(n), false, "missing x-inertia is not a visit")

block extraHeaders:
  let x = newExchange(req(@[
    ("X-Inertia", "true"),
    ("Purpose", "prefetch"),
    ("X-Inertia-Error-Bag", "login"),
    ("X-Inertia-Infinite-Scroll-Merge-Intent", "prepend")
  ]), resolver(g), tags)
  let info = requestInfo(x)
  eqBool(info.prefetch, true, "prefetch header")
  eqStr(info.errorBag, "login", "error bag header")
  eqStr(info.scrollIntent, "prepend", "scroll intent header")
  eqBool(isPrefetch(x), true, "isPrefetch helper")
finish()
