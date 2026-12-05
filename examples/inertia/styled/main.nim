## A custom HTML shell: the adapter hands the page JSON, the title, the mount
## id and the entry to a proc, and the proc owns the document. This is the
## seam a static-SSR template engine plugs into later; today it only changes
## the framing.
##
##   nimony c -o:bin/inertia-styled examples/inertia/styled/main.nim
##   ./bin/inertia-styled      # http://localhost:18082
##
## It mounts the same routes and shared props as the app example; only the
## shell changes. That is what makes the client survive a server swap.

import std/[syncio, envvars, strutils, logging]
import stratus
import jot
import ../demo

var logger = newConsoleLogger(fmtStr = verboseFmtStr)
addHandler(logger)

proc paperShell(): RootTemplate =
  result = rootTemplate(proc (ctx: RootContext): string {.closure.} =
    result = "<!doctype html>\n" &
      "<html lang=\"en\">\n" &
      "<head>\n" &
      "  <meta charset=\"utf-8\">\n" &
      "  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n" &
      "  <meta name=\"theme-color\" content=\"#f6f2ea\">\n" &
      "  <title>" & escapeHtml(ctx.title) & "</title>\n" &
      "</head>\n" &
      "<body class=\"paper\">\n" &
      "  <div class=\"ribbon\">custom RootTemplate · static SSR lands here</div>\n" &
      "  <script data-page=\"" & ctx.id & "\" type=\"application/json\">" &
        ctx.pageJson & "</script>\n" &
      "  <div id=\"" & ctx.id & "\"></div>\n" &
      "  <script type=\"module\" src=\"" & ctx.entry & "\"></script>\n" &
      "</body>\n" &
      "</html>\n")

proc home(x: Exchange) {.passive.} =
  demoHome(x, "A custom shell, the same page object. The ribbon is the shell; everything below it is drift.", "Paper")

# The adapter (and its custom shell) travels in the middleware closure.
let app = stratus(newGraph())
  .around(inertiaMiddleware(inertia(
    version = "1",
    title = "Paper",
    shared = demoShared).withRoot(paperShell())))
  .mount("/", demoRoutes(home))

proc portFromEnv(): uint16 =
  let s = getEnv("STRATUS_PORT")
  if s.len == 0:
    result = 18082'u16
  else:
    try:
      result = uint16(parseInt(s))
    except:
      result = 18082'u16

proc main() {.passive, raises.} =
  let port = portFromEnv()
  info("inertia styled on ", port)
  run(app, defaultConfig(port))

try:
  main()
except:
  echo "server failed"
