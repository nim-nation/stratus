## stratus baseline. Run from the repository root:
##   nimony c benchmarks/stratus/main.nim
##   ./nimcache/c/<hash>/main

import std/[syncio, strutils]
import stratus

let big = repeat('x', 1024 * 1024)

proc textH(x: Exchange) {.passive.} =
  x.respond(text("Hello, World!"))

proc jsonH(x: Exchange) {.passive.} =
  x.respond(json("{\"message\":\"Hello, World!\"}"))

proc bigH(x: Exchange) {.passive.} =
  x.respond(text(big))

proc main() {.passive, raises.} =
  let g = newGraph()
  let app = stratus(g).mount("/", routes()
    .get("/text", textH)
    .get("/json", jsonH)
    .get("/big", bigH))
  var cfg = defaultConfig(3001'u16)
  cfg.maxRequests = 10_000_000   # ab -t reuses one connection past the default 1000
  run(app, cfg)

try:
  main()
except:
  echo "failed"
