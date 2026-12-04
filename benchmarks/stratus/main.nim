## stratus baseline. Run from the repository root:
##   nimony c benchmarks/stratus/main.nim
##   ./nimcache/c/<hash>/main

import std/[syncio, strutils, envvars]
import stratus

let big = repeat('x', 1024 * 1024)

proc textH(x: Exchange) {.passive.} =
  x.respond(text("Hello, World!"))

proc jsonH(x: Exchange) {.passive.} =
  x.respond(json("{\"message\":\"Hello, World!\"}"))

proc bigH(x: Exchange) {.passive.} =
  x.respond(text(big))

proc userH(x: Exchange) {.passive.} =
  let id = x.get(Path[int](name: "id"))
  x.respond(json("{\"id\":" & $id & "}"))

proc echoH(x: Exchange) {.passive.} =
  x.respond(json("{\"bytes\":" & $x.bodyText().len & "}"))

proc mwH(x: Exchange) {.passive.} =
  x.respond(text("ok"))

proc mw1(x: Exchange) {.passive.} = discard x.header("x-bench")
proc mw2(x: Exchange) {.passive.} = discard x.header("x-bench")
proc mw3(x: Exchange) {.passive.} = discard x.header("x-bench")

proc main() {.passive, raises.} =
  let g = newGraph()
  let app = stratus(g).mount("/", routes()
    .get("/text", textH)
    .get("/json", jsonH)
    .get("/big", bigH)
    .get("/users/:id", userH)
    .post("/echo", echoH)
    .get("/mw")
      .before(mw1)
      .before(mw2)
      .before(mw3)
      .handle(mwH))
  var cfg = defaultConfig(3001'u16)
  cfg.maxRequests = 10_000_000   # oha -z reuses one connection for the whole run
  let poolEnv = getEnv("STRATUS_POOL")
  if poolEnv.len > 0:
    try:
      cfg.poolSize = parseInt(poolEnv)
    except:
      discard
  run(app, cfg)

try:
  main()
except:
  echo "failed"
