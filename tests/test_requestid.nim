import std/[assertions, result, syncio]
import std/http/httpmsg
import vessel
import glyph
import stratus/http
import ./harness

{.feature: "assumeSync".}

proc handler(x: Exchange) {.passive.} =
  check(requestId(x).len == 36, "handler sees a request id")
  x.respond(text("ok"))

proc boom(x: Exchange) {.passive.} =
  x.fail(internal("request id test"))

proc silent(x: Exchange) {.passive.} = discard

proc drive(h: Handler; headers: Headers; path: string): Exchange {.passive.} =
  let req = Request(meth: "GET", methodTag: TagId(0'u32), path: path, query: "",
                    headers: headers, body: "", peer: "")
  let x = newExchange(req, resolver(newGraph()), newHttpTags())
  h(x)
  result = x

let defaultCfg = defaultRequestIdConfig()
eqStr(defaultCfg.header, "X-Request-ID", "default header")
eqBool(defaultCfg.trustIncoming, true, "default trusts a valid incoming id")

let withDefault = chain(terminal(handler), @[requestIdMiddleware()])
let withCustom = chain(terminal(handler),
  @[requestIdMiddleware(RequestIdConfig(header: "X-Trace",
                                        trustIncoming: false))])
let withEmptyHeader = chain(terminal(handler),
  @[requestIdMiddleware(RequestIdConfig(header: "", trustIncoming: true))])
let withBoom = chain(terminal(boom), @[requestIdMiddleware()])
let withMissing = chain(terminal(silent), @[requestIdMiddleware()])

let generated = drive(withDefault, newSeq[Header](), "/")
eqInt(generated.pending.status, 200, "generated status")
let generatedId = generated.pending.headers.get("X-Request-ID")
case parseUuid(generatedId)
of Ok(u):
  eqBool(version(u) == uv7, true, "generated id is v7")
  eqBool(variant(u) == uvRFC9562, true, "generated id has the RFC variant")
of Err(e):
  raiseAssert("generated id is not a UUID: " & e.message)
eqStr(requestId(generated), generatedId, "scope sees the same id")

let secondGenerated = drive(withDefault, newSeq[Header](), "/")
let secondId = secondGenerated.pending.headers.get("X-Request-ID")
check(secondId != generatedId, "two requests get different ids")
check(generatedId < secondId, "generated ids are time-ordered")

var incoming = newSeq[Header]()
incoming.add("X-Request-ID", "C232AB00-9414-11EC-B3C8-9F6BDECED846")
let reused = drive(withDefault, incoming, "/")
eqStr(reused.pending.headers.get("X-Request-ID"),
      "c232ab00-9414-11ec-b3c8-9f6bdeced846", "valid incoming id normalised")
eqStr(requestId(reused), "c232ab00-9414-11ec-b3c8-9f6bdeced846", "scope keeps incoming")

var invalid = newSeq[Header]()
invalid.add("X-Request-ID", "not-a-uuid")
let replaced = drive(withDefault, invalid, "/")
check(replaced.pending.headers.get("X-Request-ID") != "not-a-uuid",
      "invalid incoming id replaced")
check(replaced.pending.headers.get("X-Request-ID").len == 36,
      "replacement is canonical")

var custom = newSeq[Header]()
custom.add("X-Trace", "C232AB00-9414-11EC-B3C8-9F6BDECED846")
let forced = drive(withCustom, custom, "/")
check(forced.pending.headers.get("X-Trace") != "c232ab00-9414-11ec-b3c8-9f6bdeced846",
      "trustIncoming = false ignores the client value")
check(forced.pending.headers.get("X-Request-ID").len == 0,
      "custom header does not leak into the default")
check(forced.pending.headers.get("X-Trace").len == 36, "custom header answered")

let fallback = drive(withEmptyHeader, newSeq[Header](), "/")
check(fallback.pending.headers.get("X-Request-ID").len == 36,
      "empty configured header falls back to X-Request-ID")
eqStr(requestId(fallback), fallback.pending.headers.get("X-Request-ID"),
      "fallback scope id matches")

let missEx = drive(withMissing, newSeq[Header](), "/missing")
eqInt(missEx.pending.status, 404, "404 still answered")
check(missEx.pending.headers.get("X-Request-ID").len == 36,
      "404 carries a request id")
eqStr(requestId(missEx), missEx.pending.headers.get("X-Request-ID"),
      "404 scope id matches")

let boomEx = drive(withBoom, newSeq[Header](), "/boom")
eqInt(boomEx.pending.status, 500, "fail path answered 500")
check(boomEx.pending.headers.get("X-Request-ID").len == 36,
      "500 carries a request id")
eqStr(requestId(boomEx), boomEx.pending.headers.get("X-Request-ID"),
      "500 scope id matches")

let req = Request(meth: "GET", methodTag: TagId(0'u32), path: "/", query: "",
                  headers: newSeq[Header](), body: "", peer: "")
let noMiddleware = newExchange(req, resolver(newGraph()), newHttpTags())
eqStr(requestId(noMiddleware), "", "accessor is empty without middleware")

finish()
