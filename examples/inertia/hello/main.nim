## The smallest Inertia page.
##
##   nimony c -o:bin/inertia-hello examples/inertia/hello/main.nim
##   ./bin/inertia-hello
##
## Optional: cp examples/inertia/hello/.env.example examples/inertia/hello/.env
##   curl -i localhost:18080/
##   curl -i -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' localhost:18080/
##
## The UI lives in ../ui; this example points the shell at its own minimal
## entry (src/views/hello.tsx), not the full app shell. No navigation, no
## dead links: one handler, one page object, one page component.

import std/[syncio, logging]
import stratus
import jot
import ../../common/env

var logger = newConsoleLogger(fmtStr = verboseFmtStr)
addHandler(logger)

let configEnv = loadOrExit(@["examples/inertia/hello/.env"])
let entry = configEnv.getString("STRATUS_INERTIA_ENTRY", "/src/views/hello.tsx").valueOrExit()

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
  .mount("/", routes().get("/", home))

proc main() {.passive, raises.} =
  let port = configEnv.getPort("STRATUS_PORT", 18080'u16).valueOrExit()
  info("inertia hello on ", port)
  info("entry ", entry)
  run(app, defaultConfig(port))

try:
  main()
except:
  echo "server failed"
