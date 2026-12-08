## A minimal stratus server.
##
##   nimony c -o:bin/stratus-hello examples/hello/main.nim
##   ./bin/stratus-hello
##
## Optional: export the variables from examples/hello/.env.example
##   curl -i localhost:8080/api/health
##   curl -i localhost:8080/api/nope
##
## Set STRATUS_PORT to listen elsewhere (the integration test uses 18080).
## Set STRATUS_BODY_LIMIT to lower/raise the 413 threshold (integration uses 16).

import std/[syncio, logging]
import vessel
import stratus/http
import stratus/serve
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

proc main() {.passive, raises.} =
  let port = envPort("STRATUS_PORT", 8080'u16)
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
  cfg.bodyLimit = envInt("STRATUS_BODY_LIMIT", 1024 * 1024)
  run(app, cfg)

try:
  main()
except:
  echo "server failed"
