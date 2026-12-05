## The smallest Inertia page.
##
##   nimony c -o:bin/inertia-hello examples/inertia/hello/main.nim
##   ./bin/inertia-hello
##   curl -i localhost:18080/
##   curl -i -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' localhost:18080/
##
## The UI lives in ../ui; this example points the shell at its own minimal
## entry (src/views/hello.tsx), not the full app shell. No navigation, no
## dead links: one handler, one page object, one page component.

import std/[syncio, envvars, strutils, logging]
import stratus
import jot

var logger = newConsoleLogger(fmtStr = verboseFmtStr)
addHandler(logger)

proc home(x: Exchange) {.passive.} =
  let p = page("Hello")
    .put("message", "A single file, one page object, no templates.")
  x.respondPage(p)

proc portFromEnv(): uint16 =
  let s = getEnv("STRATUS_PORT")
  if s.len == 0:
    result = 18080'u16
  else:
    try:
      result = uint16(parseInt(s))
    except:
      result = 18080'u16

proc entryFromEnv(): string =
  let s = getEnv("STRATUS_INERTIA_ENTRY")
  if s.len == 0:
    result = "/src/views/hello.tsx"
  else:
    result = s

# The adapter lives in the middleware closure; the handler never sees it.
# Built at module level: Nimony 0.6.5 mislowers a local App whose middleware
# seq holds a capturing closure, when it is built inside a passive proc.
let app = stratus(newGraph())
  .around(inertiaMiddleware(inertia(
    version = "1",
    title = "Hello",
    entry = entryFromEnv())))
  .mount("/", routes().get("/", home))

proc main() {.passive, raises.} =
  let port = portFromEnv()
  info("inertia hello on ", port)
  info("entry ", entryFromEnv())
  run(app, defaultConfig(port))

try:
  main()
except:
  echo "server failed"
