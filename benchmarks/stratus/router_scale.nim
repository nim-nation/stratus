## Router scale check: route count, group variant and seal time.
## Run from the repository root:
##   nimony c -o:nimcache/bench-router-scale benchmarks/stratus/router_scale.nim
##   ROUTES=120 ./nimcache/bench-router-scale
##   ROUTES=1000 GROUP_COUNT=12 ./nimcache/bench-router-scale
##   SEAL_ONLY=1 ROUTES=1000 GROUP_COUNT=12 ./nimcache/bench-router-scale
import std/[syncio, strutils, envvars]
import stratus

proc cpuClock(): clong {.importc: "clock", header: "<time.h>".}
const CLOCKS_PER_SEC = 1_000_000

proc intEnv(name: string; fallback: int): int =
  let s = getEnv(name)
  if s.len == 0:
    return fallback
  try:
    result = parseInt(s)
  except:
    result = fallback

proc okH(x: Exchange) {.passive.} =
  x.respond(text("ok"))

proc buildRoutes(count, groups: int): Router =
  ## groups == 0: flat /rN/:id. groups > 0: /gN/rM/:id under a group.
  var root = routes()
  if groups <= 0:
    var flat = routes()
    var i = 0
    while i < count:
      flat = flat.get("/r" & $i & "/:id", okH)
      inc i
    discard root.mount(flat)
  else:
    var per = count div groups
    if per < 1:
      per = 1
    var gi = 0
    while gi < groups:
      var grp = group("/g" & $gi)
      var j = 0
      while j < per:
        grp = grp.get("/r" & $j & "/:id", okH)
        inc j
      discard root.mount(grp)
      inc gi
  result = root

proc main() {.passive, raises.} =
  let count = intEnv("ROUTES", 120)
  let groups = intEnv("GROUP_COUNT", 0)
  let app = stratus(newGraph()).mount(buildRoutes(count, groups))
  let t0 = cpuClock()
  let sealed = app.seal().need()
  let t1 = cpuClock()
  echo "routes=", sealed.routeCount,
       " groups=", groups,
       " seal_ticks=", t1 - t0,
       " seal_ms=", float64(t1 - t0) * 1000.0 / float64(CLOCKS_PER_SEC)
  if getEnv("SEAL_ONLY") == "1":
    return

  var cfg = defaultConfig(uint16(intEnv("PORT", 3007)))
  cfg.maxRequests = 10_000_000
  let poolEnv = getEnv("STRATUS_POOL")
  if poolEnv.len > 0:
    try:
      cfg.poolSize = parseInt(poolEnv)
    except:
      discard
  run(sealed, cfg)

try:
  main()
except:
  echo "failed"
