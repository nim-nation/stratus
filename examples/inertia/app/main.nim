## The full Inertia demo, served by Nimony and rendered by drift.
##
##   nimony c -o:bin/inertia-app examples/inertia/app/main.nim
##   ./bin/inertia-app
##
## Optional: export the variables from examples/inertia/app/.env.example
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
proc envString(name: string, fallback: string): string =
  let v = getEnv(name)
  if v.len == 0: fallback else: v
let entry = envString("STRATUS_INERTIA_ENTRY", "/src/views/app.tsx")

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
    shared = demoShared,
    ui = "examples/inertia/ui/dist/assets")))
  .mount(demoRoutes(home))

proc main() {.passive, raises.} =
  let port = envPort("STRATUS_PORT", 8080'u16)
  info("inertia app on ", port)
  info("entry ", entry)
  var cfg = defaultConfig(port)
  cfg.bodyLimit = envInt("STRATUS_BODY_LIMIT", 1024 * 1024)
  run(app, cfg)

try:
  main()
except:
  echo "server failed"
