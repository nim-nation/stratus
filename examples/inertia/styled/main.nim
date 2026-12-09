## A custom HTML shell: the adapter hands the page JSON, the title, the mount
## id and the entry to a proc, and the proc owns the document. This is the
## seam a static-SSR template engine plugs into later; today it only changes
## the framing.
##
##   nimony c -o:bin/inertia-styled examples/inertia/styled/main.nim
##   ./bin/inertia-styled      # http://localhost:18082
##
## Optional: export the variables from examples/inertia/styled/.env.example
##
## It mounts the same routes and shared props as the app example; only the
## shell changes. That is what makes the client survive a server swap.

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

proc envString(name: string; fallback: string): string =
  let v = getEnv(name)
  if v.len == 0: fallback else: v

let entry = envString("STRATUS_INERTIA_ENTRY", "/src/views/app.tsx")

proc paperShell(): RootTemplate =
  result = rootTemplate(proc (ctx: RootContext): string {.closure.} =
    result = "<!doctype html>\n" &
      "<html lang=\"en\">\n" &
      "<head>\n" &
      "  <meta charset=\"utf-8\">\n" &
      "  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n" &
      "  <meta name=\"theme-color\" content=\"#f6f2ea\">\n" &
      "  <title>" & escapeHtml(ctx.title) & "</title>\n"
    var i = 0
    while i < ctx.styles.len:
      result.add "  <link rel=\"stylesheet\" href=\"" &
        escapeHtml(ctx.styles[i]) & "\">\n"
      inc i
    result.add "</head>\n" &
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
    entry = entry,
    shared = demoShared,
    ui = "examples/inertia/ui/dist/assets").withRoot(paperShell())))
  .mount(demoRoutes(home))

proc main() {.passive, raises.} =
  let port = envPort("STRATUS_PORT", 18082'u16)
  info("inertia styled on ", port)
  run(app, defaultConfig(port))

try:
  main()
except:
  echo "server failed"
