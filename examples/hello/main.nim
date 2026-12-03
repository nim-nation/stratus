## A minimal stratus server.
##
##   nimony c -r examples/hello/main.nim
##   curl -i localhost:8080/api/health
##   curl -i localhost:8080/api/nope
##
## Set STRATUS_PORT to listen elsewhere (the integration test uses 18080).

import std/[syncio, envvars, strutils]
import stratus/dep
import stratus/http
import stratus/serve

proc health(x: Exchange) {.passive.} =
  x.respond(text("ok"))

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

proc main() {.passive, raises.} =
  let g = newGraph()
  let app = stratus(g)
    .mount("/api", routes()
      .use(problemJson())
      .get("/health", health)
      .get("/users", listUsers)
      .get("/users/:id", getUser))
  run(app, defaultConfig(portFromEnv()))

try:
  main()
except:
  echo "server failed"
