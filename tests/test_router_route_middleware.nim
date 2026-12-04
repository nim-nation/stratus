import std/[syncio, assertions, strutils]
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

proc plain(x: Exchange) {.passive.} =
  x.respond(text("plain"))

func guarded(l: Log): Handler =
  result = proc (x: Exchange) {.passive, closure.} =
    l.items.add("handler")
    x.respond(text("guarded"))

proc stopper(x: Exchange) {.passive.} =
  x.respond(text("stopped", 403))

var g = newGraph()
let tags = newHttpTags()
let log = Log(items: @[])

let app = stratus(g)
  .around(record(log, "app"))
  .mount("/", routes()
    .get("/plain", plain)
    .get("/guarded")
      .around(record(log, "route"))
      .onResponse(addHeader("x-route", "yes"))
      .handle(guarded(log))
    .get("/stopped")
      .before(stopper)
      .handle(guarded(log))
    .route("GET", "/generic")
      .around(record(log, "generic"))
      .handle(plain))

let sealed =
  case app.seal()
  of Ok(s): s
  of Err(e): raiseAssert("seal failed: " & $e)

proc drive(s: Sealed; path: string): Exchange =
  let req = Request(meth: "GET", methodTag: TagId(0'u32), path: path, query: "",
                    headers: newSeq[Header](), body: "", peer: "")
  let x = newExchange(req, resolver(g), tags)
  s.dispatch(x)
  result = x

# Plain route: only the app middleware.
let a = drive(sealed, "/plain")
eqInt(a.pending.status, 200, "plain status")
eqInt(log.items.len, 2, "plain count")
eqStr(log.items[0], "app:before", "plain app before")
eqStr(log.items[1], "app:after", "plain app after")

# Route middleware wraps only its route and runs inside the app middleware.
log.items = @[]
let b = drive(sealed, "/guarded")
eqInt(b.pending.status, 200, "guarded status")
eqStr(b.pending.data, "guarded", "guarded body")
eqStr(b.pending.headers.get("x-route"), "yes", "route response filter")
eqInt(log.items.len, 5, "guarded count")
eqStr(log.items[0], "app:before", "guarded app before")
eqStr(log.items[1], "route:before", "guarded route before")
eqStr(log.items[2], "handler", "guarded handler")
eqStr(log.items[3], "route:after", "guarded route after")
eqStr(log.items[4], "app:after", "guarded app after")

# The filter stops the route handler but the outer middleware still finishes.
log.items = @[]
let c = drive(sealed, "/stopped")
eqInt(c.pending.status, 403, "stopped status")
eqStr(c.pending.data, "stopped", "stopped body")
eqInt(log.items.len, 2, "stopped count")
eqStr(log.items[0], "app:before", "stopped app before")
eqStr(log.items[1], "app:after", "stopped app after")

# The generic route("GET", path) builder works too.
log.items = @[]
let d = drive(sealed, "/generic")
eqInt(d.pending.status, 200, "generic status")
eqInt(log.items.len, 4, "generic count")
eqStr(log.items[0], "app:before", "generic app before")
eqStr(log.items[1], "generic:before", "generic route before")
eqStr(log.items[2], "generic:after", "generic route after")
eqStr(log.items[3], "app:after", "generic app after")

finish()