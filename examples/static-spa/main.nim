## A SPA and nothing else: the build directory is the site.
##
##   nimony c -o:bin/static-spa examples/static-spa/main.nim
##   ./bin/static-spa          # http://localhost:18090
##
## `staticRouter` serves every declared file of the build; `spaFallback`
## answers the client-side routes with the index. The server never learns
## which framework produced the bundle: a Vite/React build is exactly this
## shape (index.html at the root, hashed files under assets/).

import std/[syncio, envvars, logging, strutils, result]
import stratus

var logger = newConsoleLogger(fmtStr = verboseFmtStr)
addHandler(logger)

proc envPort(name: string; fallback: uint16): uint16 =
  let v = getEnv(name)
  if v.len == 0: return fallback
  try:
    result = parseInt(v).uint16
  except ErrorCode:
    echo "invalid ", name, ": ", v
    quit(1)

# The build is read once, at boot. The prefix is the root: a SPA owns "/" and
# its chunks live under /assets/ by convention of the bundler.
let site = case assetsIn("examples/static-spa/public", prefix = "/")
  of Ok(a): a
  of Err(e):
    echo "assets: ", $e
    quit(1)

# One call for the site, one for the client routes. The router still owns
# every declared file; the fallback only rewrites a 404 that accepts HTML.
let app = stratus(newGraph())
  .around(spaFallback(site))
  .mount(staticRouter(site))

proc main() {.passive, raises.} =
  let port = envPort("STRATUS_PORT", 18090'u16)
  info("static spa on ", port, " (", site.count, " files)")
  run(app, defaultConfig(port))

try:
  main()
except:
  echo "server failed"