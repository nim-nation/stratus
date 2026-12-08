## HTTP feature tour: the pieces the Inertia examples do not exercise.
##
##   nimony c -o:bin/http-features examples/http-features/main.nim
##   ./bin/http-features
##
## Optional: export the variables from examples/http-features/.env.example
##
##   curl -i localhost:18084/health
##   curl -i localhost:18084/empty
##   curl -i localhost:18084/stream
##   curl -i localhost:18084/redirect
##   curl -i localhost:18084/header
##   curl -i localhost:18084/peer
##   curl -i localhost:18084/request-id
##   curl -i localhost:18084/api/users/7
##   curl -i localhost:18084/api/v1/health
##   curl -i localhost:18084/api/nope
##   curl -i localhost:18084/api/v1/nope
##   curl -i localhost:18084/internal/health
##   curl -i -X PUT    localhost:18084/resources/7
##   curl -i -X PATCH  localhost:18084/resources/7
##   curl -i -X DELETE localhost:18084/resources/7
##   curl -i localhost:18084/guarded?demo=1
##   curl -i localhost:18084/guarded
##
## The startup log prints the sealed manifest. STRATUS_PORT changes the port;
## STRATUS_BODY_LIMIT changes the 413 threshold (default 4096 here).

import std/[syncio, streamio, logging]
import std/paths as filepaths
import stratus
import std/[envvars, strutils]

var logger = newConsoleLogger(fmtStr = verboseFmtStr)
addHandler(logger)


proc envPort(name: string, fallback: uint16): uint16 =
  let v = getEnv(name)
  if v.len == 0: return fallback
  try:
    result = parseInt(v).uint16
  except ErrorCode:
    echo "invalid ", name, ": ", v
    quit(1)

# Env config from the process environment only (no .env file loading):
# export the variables listed in .env.example, or accept the defaults.
proc envInt(name: string, fallback: int): int =
  let v = getEnv(name)
  if v.len == 0: return fallback
  try:
    result = parseInt(v)
  except ErrorCode:
    echo "invalid ", name, ": ", v
    quit(1)

# A custom IntoResponse: the value knows its representation.
type HealthDto = object
  ok: bool

proc intoResponse(h: HealthDto): Response =
  let v = if h.ok: "true" else: "false"
  json("{\"ok\":" & v & "}")

# A custom FaultRenderer with configuration captured at seal time.
func prefixed(prefix: string): FaultRenderer =
  result = renderer(proc (x: Exchange; f: Fault): Response {.closure.} =
    if f.kind == Internal:
      result = text(prefix & titleOf(f), statusOf(f))
    else:
      result = text(prefix & titleOf(f) & ": " & detailOf(f), statusOf(f)))

func withServerTag(): Middleware =
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      next(x)
      if x.isAnswered:
        x.pending.setHeader("x-feature", "on")

func withRouteTag(): Middleware =
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      next(x)
      if x.isAnswered:
        x.pending.setHeader("x-route", "feature")

func serverHeader(): ResponseFilter =
  result = proc (r: var Response) {.closure.} =
    r.setHeader("x-server", "http-features")

proc requireDemo(x: Exchange) {.passive.} =
  if x.queryParam("demo") != "1":
    x.fail(unauthenticated("add ?demo=1"))

proc health(x: Exchange) {.passive.} =
  x.respond(HealthDto(ok: true))

proc emptyH(x: Exchange) {.passive.} =
  x.respond(empty(204))

proc headerH(x: Exchange) {.passive.} =
  x.respond(text("with a header").withHeader("X-With-Header", "yes"))

proc redirectH(x: Exchange) {.passive.} =
  x.respond(redirect("/health"))

proc streamH(x: Exchange) {.passive.} =
  try:
    x.respond(stream(openReader(filepaths.path("README.md")), 200, "text/plain"))
  except:
    x.fail(notFound("README.md"))

proc userH(x: Exchange) {.passive.} =
  let id = x.pathInt("id")
  if id <= 0:
    x.fail(invalid("id", "must be positive"))
  else:
    x.respond(text("user " & $id))

proc getResourceH(x: Exchange) {.passive.} =
  x.respond(text("GET " & x.pathParam("id")))

proc replaceH(x: Exchange) {.passive.} =
  x.respond(text("PUT " & x.pathParam("id")))

proc patchH(x: Exchange) {.passive.} =
  x.respond(text("PATCH " & x.pathParam("id")))

proc deleteH(x: Exchange) {.passive.} =
  x.respond(text("DELETE " & x.pathParam("id")))

proc guardedH(x: Exchange) {.passive.} =
  x.respond(text("guarded ok"))

proc peerH(x: Exchange) {.passive.} =
  x.respond(text(x.req.peer))

proc requestIdH(x: Exchange) {.passive.} =
  x.respond(text(requestId(x)))

proc boom(x: Exchange) {.passive.} =
  x.fail(internal("feature demo: this string stays in the log"))

let web = group("")
  .get("/health", health)
  .get("/empty", emptyH)
  .get("/header", headerH)
  .get("/peer", peerH)
  .get("/request-id", requestIdH)
  .get("/redirect", redirectH)
  .get("/stream", streamH)
  .get("/resources/:id").around(withRouteTag()).handle(getResourceH)
  .put("/resources/:id", replaceH)
  .patch("/resources/:id", patchH)
  .delete("/resources/:id", deleteH)
  .get("/guarded").before(requireDemo).handle(guardedH)

let api = group("/api")
  .render(prefixed("api: "))
  .get("/users/:id", userH)
  .get("/boom", boom)
  .mount(group("/v1").get("/health", health))

let internal = group("/internal")
  .render(faultText())
  .get("/health", health)

let app = stratus(newGraph())
  .around(requestIdMiddleware())
  .around(withServerTag())
  .onResponse(serverHeader())
  .mount(web)
  .mount(api)
  .mount(internal)

proc main() {.passive, raises.} =
  let sealed = app.seal().need()
  let port = envPort("STRATUS_PORT", 18084'u16)
  info("http-features on ", port, " with ", sealed.routeCount, " routes")
  var man = sealed.manifest
  var i = 0
  while i < man.routes.len:
    info(man.routes[i].meth, " ", man.routes[i].path)
    inc i
  var cfg = defaultConfig(port)
  cfg.bodyLimit = envInt("STRATUS_BODY_LIMIT", 4096)
  cfg.poolSize = 2
  run(sealed, cfg)

try:
  main()
except:
  echo "server failed"