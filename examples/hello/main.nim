## A minimal stratus server.
##
##   nimony c -o:bin/stratus-hello examples/hello/main.nim
##   ./bin/stratus-hello
##
## Optional: cp examples/hello/.env.example examples/hello/.env
##   curl -i localhost:8080/api/health
##   curl -i localhost:8080/api/nope
##
## Set STRATUS_PORT to listen elsewhere (the integration test uses 18080).
## Set STRATUS_BODY_LIMIT to lower/raise the 413 threshold (integration uses 16).

import std/[syncio, logging]
import vessel
import stratus/http
import stratus/serve
import ../common/env

var logger = newConsoleLogger(fmtStr = verboseFmtStr)
addHandler(logger)

let configEnv = loadOrExit(@["examples/hello/.env"])

func withServerTag(): Middleware =
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      next(x)
      x.pending.setHeader("x-stratus", "demo")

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
  let port = configEnv.getPort("STRATUS_PORT", 8080'u16).valueOrExit()
  info("running on port ", port)
  let g = newGraph()
  let app = stratus(g)
    .around(withServerTag())
    .mount("/api",
      routes()
        .render(problemJson())
        .get("/health", health)
        .get("/users", listUsers)
        .get("/users/:id", getUser)
    )
  var cfg = defaultConfig(port)
  cfg.bodyLimit = configEnv.getInt("STRATUS_BODY_LIMIT", 1024 * 1024).valueOrExit()
  run(app, cfg)

try:
  main()
except:
  echo "server failed"
