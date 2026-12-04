import std/[syncio, assertions]
import std/result
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

type Log = ref object
  items: seq[string]

func record(l: Log; name: string): Middleware =
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      l.items.add(name & ":before")
      next(x)
      l.items.add(name & ":after")

func addHeader(name, value: string): ResponseFilter =
  result = proc (r: var Response) {.closure.} =
    r.setHeader(name, value)

func addBang(): ResponseFilter =
  result = proc (r: var Response) {.closure.} =
    if r.body == bkBytes:
      r.data = r.data & "!"

proc handler(x: Exchange) {.passive.} =
  x.respond(text("hi"))

proc silent(x: Exchange) {.passive.} =
  discard

proc stopper(x: Exchange) {.passive.} =
  x.respond(text("stopped", 403))

proc drive(h: Handler; path: string): Exchange {.passive.} =
  let req = Request(meth: "GET", methodTag: TagId(0'u32), path: path, query: "",
                    headers: newSeq[Header](), body: "", peer: "")
  let x = newExchange(req, resolver(newGraph()), newHttpTags())
  h(x)
  result = x

# Around order: a before, b before, handler, b after, a after.
let log = Log(items: @[])
let ordered = chain(terminal(handler),
                    @[record(log, "a"), record(log, "b")])
let orderedEx = drive(ordered, "/x")
eqInt(orderedEx.pending.status, 200, "ordered status")
eqStr(orderedEx.pending.data, "hi", "ordered body")
eqInt(log.items.len, 4, "ordered count")
eqStr(log.items[0], "a:before", "outer before")
eqStr(log.items[1], "b:before", "inner before")
eqStr(log.items[2], "b:after", "inner after")
eqStr(log.items[3], "a:after", "outer after")

# Post filters mutate the answered response in place.
let filtered = chain(terminal(handler),
                     @[onResponse(addHeader("x-after", "yes")),
                       onResponse(addBang())])
let filteredEx = drive(filtered, "/x")
eqInt(filteredEx.pending.status, 200, "filtered status")
eqStr(filteredEx.pending.data, "hi!", "filtered body")
eqStr(filteredEx.pending.headers.get("x-after"), "yes", "filtered header")

# A pre-handler can answer and stop the rest of the chain.
let stopLog = Log(items: @[])
let stopped = chain(terminal(handler),
                    @[filter(stopper), record(stopLog, "never")])
let stoppedEx = drive(stopped, "/x")
eqInt(stoppedEx.pending.status, 403, "stopped status")
eqStr(stoppedEx.pending.data, "stopped", "stopped body")
eqInt(stopLog.items.len, 0, "stopped skips later middleware")

# The route-level terminal 404 is visible to response filters.
let miss = chain(terminal(silent),
                 @[onResponse(addHeader("x-miss", "yes"))])
let missEx = drive(miss, "/missing")
eqInt(missEx.pending.status, 404, "terminal 404 status")
eqStr(missEx.pending.headers.get("x-miss"), "yes", "terminal 404 post-processed")

finish()