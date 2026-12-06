## The full Inertia demo, served by Nimony and rendered by drift.
##
##   nimony c -o:bin/inertia-app examples/inertia/app/main.nim
##   ./bin/inertia-app
##
## Optional: cp examples/inertia/app/.env.example examples/inertia/app/.env
##
## Then, in examples/inertia/ui:
##   pnpm install
##   pnpm dev            # proxies everything but /src to this server
##
## The server is stateless on purpose: the demo passes the flash through the
## redirect URL, so there is no session store to hide.

import std/[syncio, logging]
import stratus
import jot
import ../demo
import ../../common/env

var logger = newConsoleLogger(fmtStr = verboseFmtStr)
addHandler(logger)

let configEnv = loadOrExit(@["examples/inertia/app/.env"])
let entry = configEnv.getString("STRATUS_INERTIA_ENTRY", "/src/views/app.tsx").valueOrExit()

proc home(x: Exchange) {.passive.} =
  demoHome(x, "A Nimony server, a Solid client, one page object.", "")

# The adapter lives in the middleware closure; no handler receives it.
# Built at module level: 0.6.5 mislowers a local App whose middleware seq
# holds a capturing closure inside a passive proc.
let app = stratus(newGraph())
  .around(inertiaMiddleware(inertia(
    version = "1",
    title = "Nimony × drift",
    entry = entry,
    shared = demoShared)))
  .mount("/", demoRoutes(home))

proc main() {.passive, raises.} =
  let port = configEnv.getPort("STRATUS_PORT", 8080'u16).valueOrExit()
  info("inertia app on ", port)
  info("entry ", entry)
  var cfg = defaultConfig(port)
  cfg.bodyLimit = configEnv.getInt("STRATUS_BODY_LIMIT", 1024 * 1024).valueOrExit()
  run(app, cfg)

try:
  main()
except:
  echo "server failed"
