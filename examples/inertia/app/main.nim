## The full Inertia demo, served by Nimony and rendered by drift.
##
##   nimony c -o:bin/inertia-app examples/inertia/app/main.nim
##   ./bin/inertia-app
##
## Then, in examples/inertia/ui:
##   pnpm install
##   pnpm dev            # proxies everything but /src to this server
##
## The server is stateless on purpose: the demo passes the flash through the
## redirect URL, so there is no session store to hide.

import std/[syncio, envvars, strutils, logging]
import stratus
import jot
import ../demo

var logger = newConsoleLogger(fmtStr = verboseFmtStr)
addHandler(logger)

proc portFromEnv(): uint16 =
  let s = getEnv("STRATUS_PORT")
  if s.len == 0:
    result = 8080'u16
  else:
    try:
      result = uint16(parseInt(s))
    except:
      result = 8080'u16

proc entryFromEnv(): string =
  let s = getEnv("STRATUS_INERTIA_ENTRY")
  if s.len == 0:
    result = "/src/views/app.tsx"
  else:
    result = s

proc bodyLimitFromEnv(): int =
  let s = getEnv("STRATUS_BODY_LIMIT")
  if s.len == 0:
    result = 1024 * 1024
  else:
    try:
      result = parseInt(s)
    except:
      result = 1024 * 1024

proc home(x: Exchange) {.passive.} =
  demoHome(x, "A Nimony server, a Solid client, one page object.", "")

# The adapter lives in the middleware closure; no handler receives it.
# Built at module level: 0.6.5 mislowers a local App whose middleware seq
# holds a capturing closure inside a passive proc.
let app = stratus(newGraph())
  .around(inertiaMiddleware(inertia(
    version = "1",
    title = "Nimony × drift",
    entry = entryFromEnv(),
    shared = demoShared)))
  .mount("/", demoRoutes(home))

proc main() {.passive, raises.} =
  info("inertia app on ", portFromEnv())
  info("entry ", entryFromEnv())
  var cfg = defaultConfig(portFromEnv())
  cfg.bodyLimit = bodyLimitFromEnv()
  run(app, cfg)

try:
  main()
except:
  echo "server failed"
