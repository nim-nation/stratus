## Groups: a Router with a relative prefix, mounted under its own path.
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

func handler(l: Log): Handler =
  result = proc (x: Exchange) {.passive, closure.} =
    l.items.add("handler")
    x.respond(text("ok"))

func addHeader(name, value: string): ResponseFilter =
  result = proc (r: var Response) {.closure.} =
    r.setHeader(name, value)

proc users(x: Exchange) {.passive.} =
  x.respond(text("users"))

proc health(x: Exchange) {.passive.} =
  x.respond(text("health"))

proc plain(x: Exchange) {.passive.} =
  x.respond(text("plain"))

proc userH(x: Exchange) {.passive.} =
  x.respond(text(x.pathParam("id")))

proc tenantH(x: Exchange) {.passive.} =
  x.respond(text(x.pathParam("tenant")))

proc stopper(x: Exchange) {.passive.} =
  x.respond(text("stopped", 403))

proc sealOrDie(a: App): Sealed =
  case a.seal()
  of Ok(s): result = s
  of Err(e): raiseAssert("seal failed: " & $e)

proc drive(s: Sealed; g: Graph; path: string): Exchange =
  let req = Request(meth: "GET", methodTag: TagId(0'u32), path: path, query: "",
                    headers: newSeq[Header](), body: "", peer: "")
  let x = newExchange(req, resolver(g), newHttpTags())
  s.dispatch(x)
  result = x

# A group carries its own prefix; mount() attaches it. Nested groups compose.
var g1 = newGraph()
let api = group("/api")
  .get("/users", users)
  .mount(group("/v1").get("/health", health))
let s1 = sealOrDie(stratus(g1).mount(api))

eqStr(drive(s1, g1, "/api/users").pending.data, "users", "group route")
eqStr(drive(s1, g1, "/api/v1/health").pending.data, "health", "nested group route")
eqInt(s1.routeCount, 2, "group route count")
eqStr(s1.manifest.routes[0].path, "/api/users", "manifest group path")
eqStr(s1.manifest.routes[1].path, "/api/v1/health", "manifest nested path")

# mount(prefix, group) composes instead of replacing group.prefix.
var g2 = newGraph()
let s2 = sealOrDie(stratus(g2).mount("/outer",
  group("/api").get("/users", users)))
eqStr(drive(s2, g2, "/outer/api/users").pending.data, "users",
      "explicit mount composes")

# Prefixes are normalized: "api", "api/" and "//api//" all mean /api.
var g3 = newGraph()
let s3 = sealOrDie(stratus(g3)
  .mount("api", routes().get("/users", users))
  .mount(group("//v1//").get("/health", health)))
eqStr(drive(s3, g3, "/api/users").pending.data, "users", "mount no leading slash")
eqStr(drive(s3, g3, "/v1/health").pending.data, "health", "group repeated slash")
eqStr(s3.manifest.routes[0].path, "/api/users", "normalized manifest")

# A group is a value: mounting it twice gives two route sets.
var g4 = newGraph()
let shared = group("/api").get("/users", users)
let s4 = sealOrDie(stratus(g4).mount("/v1", shared).mount("/v2", shared))
eqStr(drive(s4, g4, "/v1/api/users").pending.data, "users", "shared group v1")
eqStr(drive(s4, g4, "/v2/api/users").pending.data, "users", "shared group v2")

# A root group behaves like routes() for matched routes.
var g5 = newGraph()
let s5 = sealOrDie(stratus(g5).mount(group("/").get("/plain", plain)))
eqStr(drive(s5, g5, "/plain").pending.data, "plain", "root group")

# Params in the route pattern still work through a group prefix.
var g6 = newGraph()
let s6 = sealOrDie(stratus(g6).mount(
  group("/api").get("/users/:id", userH)))
let u = drive(s6, g6, "/api/users/7")
eqStr(u.pending.data, "7", "group param body")
eqStr(u.pathParam("id"), "7", "group param value")

# The documented workaround for static prefixes: the :param lives in the
# route pattern. The group middleware still sees it on a matched route.
func captureTenant(l: Log): Middleware =
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      l.items.add(x.pathParam("tenant"))
      next(x)

var g12 = newGraph()
let tenantLog = Log(items: @[])
let s12 = sealOrDie(stratus(g12).mount(
  group("/tenants")
    .around(captureTenant(tenantLog))
    .get("/:tenant/users", tenantH)))
let t12 = drive(s12, g12, "/tenants/acme/users")
eqStr(t12.pending.data, "acme", "tenant route body")
eqStr(t12.pathParam("tenant"), "acme", "tenant route param")
eqInt(tenantLog.items.len, 1, "tenant middleware count")
eqStr(tenantLog.items[0], "acme", "tenant middleware sees param")

# Middleware order: app -> group -> subgroup -> route -> handler.
var g7 = newGraph()
let log = Log(items: @[])
let s7 = sealOrDie(stratus(g7)
  .around(record(log, "app"))
  .mount(group("/api")
    .around(record(log, "api"))
    .mount(group("/v1")
      .around(record(log, "v1"))
      .get("/x")
        .around(record(log, "route"))
        .handle(handler(log)))))
let x7 = drive(s7, g7, "/api/v1/x")
eqInt(x7.pending.status, 200, "middleware status")
eqInt(log.items.len, 9, "middleware steps")
eqStr(log.items[0], "app:before", "app before")
eqStr(log.items[1], "api:before", "api before")
eqStr(log.items[2], "v1:before", "v1 before")
eqStr(log.items[3], "route:before", "route before")
eqStr(log.items[4], "handler", "handler")
eqStr(log.items[5], "route:after", "route after")
eqStr(log.items[6], "v1:after", "v1 after")
eqStr(log.items[7], "api:after", "api after")
eqStr(log.items[8], "app:after", "app after")

# A group's renderer applies to its routes and to 404s under its prefix.
var g8 = newGraph()
let s8 = sealOrDie(stratus(g8)
  .onResponse(addHeader("x-app", "yes"))
  .mount(group("/api")
    .render(faultText())
    .onResponse(addHeader("x-api", "yes"))
    .get("/users", users)))
let miss8 = drive(s8, g8, "/api/nope")
eqInt(miss8.pending.status, 404, "group miss status")
eqStr(miss8.pending.headers.get("content-type"),
      "text/plain; charset=utf-8", "group miss renderer")
eqStr(miss8.pending.headers.get("x-app"), "yes", "group miss app filter")
eqStr(miss8.pending.headers.get("x-api"), "yes", "group miss group filter")

# Renderer inheritance: a child group without .render() uses the parent's.
var g9 = newGraph()
let s9 = sealOrDie(stratus(g9)
  .render(faultText())
  .mount(group("/api")
    .mount(group("/v1").get("/health", health))))
let miss9 = drive(s9, g9, "/api/v1/nope")
eqInt(miss9.pending.status, 404, "inherited renderer status")
eqStr(miss9.pending.headers.get("content-type"),
      "text/plain; charset=utf-8", "inherited renderer")

# An explicit child renderer overrides the inherited one.
var g10 = newGraph()
let s10 = sealOrDie(stratus(g10)
  .render(faultText())
  .mount(group("/api")
    .mount(group("/v1")
      .render(problemJson())
      .get("/health", health))))
let miss10 = drive(s10, g10, "/api/v1/nope")
eqStr(miss10.pending.headers.get("content-type"),
      "application/problem+json", "child renderer override")

# A group before can answer; the app-level post-filter still runs.
var g11 = newGraph()
let log11 = Log(items: @[])
let s11 = sealOrDie(stratus(g11)
  .around(record(log11, "app"))
  .onResponse(addHeader("x-app", "yes"))
  .mount(group("/api")
    .before(stopper)
    .get("/x", plain)))
let stopped = drive(s11, g11, "/api/x")
eqInt(stopped.pending.status, 403, "group before status")
eqStr(stopped.pending.data, "stopped", "group before body")
eqStr(stopped.pending.headers.get("x-app"), "yes", "group before app filter")
eqInt(log11.items.len, 2, "group before app steps")
eqStr(log11.items[0], "app:before", "group before app first")
eqStr(log11.items[1], "app:after", "group before app last")

finish()
