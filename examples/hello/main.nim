## A minimal stratus server.
##
##   nimony c -o:bin/stratus-hello examples/hello/main.nim
##   ./bin/stratus-hello
##   curl -i localhost:8080/api/health
##   curl -i localhost:8080/api/nope
##
## Set STRATUS_PORT to listen elsewhere (the integration test uses 18080).
## Set STRATUS_BODY_LIMIT to lower/raise the 413 threshold (integration uses 16).

import std/[syncio, envvars, strutils, logging]
import vessel
import stratus/http
import stratus/serve

var logger = newConsoleLogger(fmtStr = verboseFmtStr)
addHandler(logger)

func withServerTag(): Middleware =
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      next(x)
      x.pending.setHeader("x-stratus", "demo")

func withApiTag(): Middleware =
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      next(x)
      if x.isAnswered:
        x.pending.setHeader("x-api", "hello")

proc health(x: Exchange) {.passive.} =
  x.respond(text("ok!"))

proc listUsers(x: Exchange) {.passive.} =
  x.respond(json("[{\"id\":1,\"name\":\"ada\"}]"))

proc getUser(x: Exchange) {.passive.} =
  let id = x.get(Path[int](name: "id"))
  if id <= 0:
    x.fail(invalid("id", "must be positive"))
  else:
    x.respond(json("{\"id\":" & $id & ",\"name\":\"user\"}"))

proc portFromEnv(): uint16 =
  let s = getEnv("STRATUS_PORT")
  if s.len == 0:
    result = 8080'u16
  else:
    try:
      result = uint16(parseInt(s))
    except:
      result = 8080'u16

proc bodyLimitFromEnv(): int =
  let s = getEnv("STRATUS_BODY_LIMIT")
  if s.len == 0:
    result = 1024 * 1024
  else:
    try:
      result = parseInt(s)
    except:
      result = 1024 * 1024

proc main() {.passive, raises.} =
  let port = portFromEnv()
  info("running on port ", port)
  let g = newGraph()
  # A group carries its own prefix; mount attaches it. Nested groups compose.
  let api = group("/api")
    .render(problemJson())
    .around(withApiTag())
    .get("/health", health)
    .get("/users", listUsers)
    .get("/users/:id", getUser)
    .mount(group("/v1").get("/health", health))

  let app = stratus(g)
    .around(withServerTag())
    .mount(api)
  var cfg = defaultConfig(port)
  cfg.bodyLimit = bodyLimitFromEnv()
  run(app, cfg)

try:
  main()
except:
  echo "server failed"
