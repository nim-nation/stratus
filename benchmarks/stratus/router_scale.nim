## Router scale check: 120 routes, first vs last route and a 404.
## Run from the repository root:
##   nimony c -o:nimcache/bench-router-scale benchmarks/stratus/router_scale.nim
##   ./nimcache/bench-router-scale
import std/[syncio, strutils, envvars]
import stratus

proc okH(x: Exchange) {.passive.} =
  x.respond(text("ok"))

proc main() {.passive, raises.} =
  let g = newGraph()
  var r = routes()
  var i = 0
  while i < 120:
    r = r.get("/r" & $i & "/:id", okH)
    inc i
  let app = stratus(g).mount("/", r)
  var cfg = defaultConfig(3007'u16)
  cfg.maxRequests = 10_000_000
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
