import std/[syncio, assertions]
import std/result
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

type Log = ref object
  items: seq[string]

func record(l: Log; name: string): Handler =
  result = proc (x: Exchange) {.passive, closure.} =
    l.items.add(name)

func addHeader(name, value: string): ResponseFilter =
  result = proc (r: var Response) {.closure.} =
    r.setHeader(name, value)

proc teapot(x: Exchange) {.passive.} =
  if x.req.path == "/teapot":
    x.respond(text("tea", 418))

proc okH(x: Exchange) {.passive.} =
  x.respond(text("ok"))

proc sealOrDie(a: App): Sealed =
  case a.seal()
  of Ok(s): result = s
  of Err(e): raiseAssert("seal failed: " & $e)

proc drive(s: Sealed; g: Graph; path: string): Exchange =
  let req = Request(meth: "GET", methodTag: TagId(0'u32), path: path, query: "",
                    headers: newSeq[Header](), body: "", peer: "")
  let x = newExchange(req, resolver(g), newHttpTags())
  s.answer(x)
  result = x

var g = newGraph()
let log = Log(items: @[])
let app = stratus(g)
  .onResponse(addHeader("x-app", "yes"))
  .before(record(log, "app"))
  .before(teapot)
  .mount("/api", routes()
    .before(record(log, "api"))
    .onResponse(addHeader("x-api", "yes"))
    .render(problemJson())
    .get("/users", okH))
  .mount("/internal", routes()
    .render(faultText())
    .get("/health", okH))
  .mount("/v1/", routes()
    .before(record(log, "v1"))
    .render(faultText())
    .get("/health", okH))

let sealed = sealOrDie(app)

# 1. Unmatched at root: app middleware and post-filter still run.
log.items.setLen(0)
let rootMiss = drive(sealed, g, "/nope")
eqInt(rootMiss.pending.status, 404, "root miss status")
eqStr(rootMiss.pending.headers.get("x-app"), "yes", "root miss onResponse")
eqStr(rootMiss.pending.headers.get("x-api"), "", "root miss no api filter")
eqInt(log.items.len, 1, "root miss one before")
eqStr(log.items[0], "app", "root miss app before")

# 2. Unmatched under /api: app + api middleware, api renderer.
log.items.setLen(0)
let apiMiss = drive(sealed, g, "/api/nope")
eqInt(apiMiss.pending.status, 404, "api miss status")
eqStr(apiMiss.pending.headers.get("x-app"), "yes", "api miss app filter")
eqStr(apiMiss.pending.headers.get("x-api"), "yes", "api miss api filter")
eqStr(apiMiss.pending.headers.get("content-type"), "application/problem+json", "api miss renderer")
eqInt(log.items.len, 2, "api miss two befores")
eqStr(log.items[0], "app", "api miss app first")
eqStr(log.items[1], "api", "api miss api second")

# 3. Unmatched under /internal: text renderer, no api filter.
let intMiss = drive(sealed, g, "/internal/nope")
eqInt(intMiss.pending.status, 404, "internal miss status")
eqStr(intMiss.pending.headers.get("content-type"), "text/plain; charset=utf-8", "internal miss renderer")
eqStr(intMiss.pending.headers.get("x-api"), "", "internal miss no api filter")

# 4. A before can answer instead of the 404.
let tea = drive(sealed, g, "/teapot")
eqInt(tea.pending.status, 418, "before answer wins")
eqStr(tea.pending.data, "tea", "before answer body")
eqStr(tea.pending.headers.get("x-app"), "yes", "before answer post-filtered")

# 5. Trailing slash still misses through the chain.
let slash = drive(sealed, g, "/nope/")
eqInt(slash.pending.status, 404, "trailing slash miss")

# 6. A mount prefix with a trailing slash is normalized once in seal().
log.items.setLen(0)
let v1Miss = drive(sealed, g, "/v1/nope")
eqInt(v1Miss.pending.status, 404, "trailing-slash mount miss status")
eqStr(v1Miss.pending.headers.get("content-type"), "text/plain; charset=utf-8", "trailing-slash mount renderer")
eqInt(log.items.len, 2, "trailing-slash mount two befores")
eqStr(log.items[0], "app", "trailing-slash mount app first")
eqStr(log.items[1], "v1", "trailing-slash mount subtree second")

finish()