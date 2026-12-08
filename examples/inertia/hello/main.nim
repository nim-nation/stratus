## The smallest Inertia page.
##
##   nimony c -o:bin/inertia-hello examples/inertia/hello/main.nim
##   ./bin/inertia-hello
##
## Optional: export the variables from examples/inertia/hello/.env.example
##   curl -i localhost:18080/
##   curl -i -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' localhost:18080/
##
## The UI lives in ../ui; this example points the shell at its own minimal
## entry (src/views/hello.tsx), not the full app shell. No navigation, no
## dead links: one handler, one page object, one page component.

import std/[syncio, logging]
import stratus
import jot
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

proc envString(name: string, fallback: string): string =
  let v = getEnv(name)
  if v.len == 0: fallback else: v
let entry = envString("STRATUS_INERTIA_ENTRY", "/src/views/hello.tsx")

proc home(x: Exchange) {.passive.} =
  let p = page("Hello")
    .put("message", "A single file, one page object, no templates.")
  x.respondPage(p)

# The adapter lives in the middleware closure; the handler never sees it.
# Built at module level: Nimony 0.6.5 mislowers a local App whose middleware
# seq holds a capturing closure, when it is built inside a passive proc.
let app = stratus(newGraph())
  .around(inertiaMiddleware(inertia(
    version = "1",
    title = "Hello",
    entry = entry)))
  .mount(routes().get("/", home))

proc main() {.passive, raises.} =
  let port = envPort("STRATUS_PORT", 18080'u16)
  info("inertia hello on ", port)
  info("entry ", entry)
  run(app, defaultConfig(port))

try:
  main()
except:
  echo "server failed"
