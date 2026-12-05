## stratus/http/inertia/config — the adapter value and the HTML shell.
##
## The config is a plain value, not a graph entry. The middleware captures it
## at seal() and binds it into the request scope; the page terminal reads it
## from there. Handlers never receive the adapter: x.respondPage(p) is enough.
##
## The binding is vessel's LocalKey, the same mechanism a request would use
## for the current user or tenant. It is context, not a service.
##
## RootTemplate is a proc, not a string with placeholders. A template engine
## (static SSR) plugs in by rendering the same RootContext; the adapter never
## knows what produced the shell.

import std/[strutils]
import vessel
import ../exchange
import jot

type
  RootContext* = object
    ## Everything a shell needs. pageJson is already script-safe.
    id*: string
    entry*: string
    title*: string
    url*: string
    pageJson*: string

  RootRenderer* = proc (ctx: RootContext): string {.closure.}

  RootTemplate* = ref object
    render*: RootRenderer

  SharedWriter* = proc (x: Exchange; b: JsonBuilder) {.closure.}

  SharedProp* = object
    ## A prop every page carries, evaluated per request.
    name*: string
    write*: SharedWriter

  Inertia* = ref object
    ## The adapter: version handshake, shell, title and shared props.
    version*: string
    title*: string
    id*: string
    entry*: string
    root*: RootTemplate
    shared*: seq[SharedProp]

## The request-scoped binding the middleware writes and respondPage reads.
## Exported so tests can bind an adapter without mounting the middleware.
let kInertia* = localKey[Inertia]("inertia")

# ------------------------------------------------------------------ escape --

proc escapeHtml*(s: string): string =
  ## Text content: the five XML entities that matter in a title.
  result = ""
  var i = 0
  while i < s.len:
    case s[i]
    of '&': result.add "&amp;"
    of '<': result.add "&lt;"
    of '>': result.add "&gt;"
    of '"': result.add "&quot;"
    of '\'': result.add "&#39;"
    else: result.add s[i]
    inc i

proc scriptSafe*(pageJson: string): string =
  ## JSON embedded in a script element must not contain a literal '<', or a
  ## string field could close the tag. \u003c is still valid JSON.
  result = replace(pageJson, "<", "\\u003c")

# ------------------------------------------------------------------- shell --

proc rootTemplate*(render: RootRenderer): RootTemplate =
  ## Wrap a custom renderer. This is where a template engine lands.
  result = RootTemplate(render: render)

proc defaultRoot*(): RootTemplate =
  ## A minimal shell: the page script, the mount point and the entry module.
  ## No styling on purpose; the app owns its look.
  result = rootTemplate(proc (ctx: RootContext): string {.closure.} =
    result = "<!doctype html>\n" &
      "<html lang=\"en\">\n" &
      "<head>\n" &
      "  <meta charset=\"utf-8\">\n" &
      "  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n" &
      "  <title>" & escapeHtml(ctx.title) & "</title>\n" &
      "</head>\n" &
      "<body>\n" &
      "  <script data-page=\"" & escapeHtml(ctx.id) &
        "\" type=\"application/json\">" & ctx.pageJson & "</script>\n" &
      "  <div id=\"" & escapeHtml(ctx.id) & "\"></div>\n" &
      "  <script type=\"module\" src=\"" & escapeHtml(ctx.entry) &
        "\"></script>\n" &
      "</body>\n" &
      "</html>\n")

# ---------------------------------------------------------------- acceptor --

proc inertia*(version = ""; title = ""; id = "app";
              entry = "/src/views/app.tsx";
              shared: seq[SharedProp] = @[]): Inertia =
  ## Build the adapter. version is the asset version the client echoes back
  ## in X-Inertia-Version; leave it empty to disable the 409 handshake.
  ## The default shell is defaultRoot(); replace it with withRoot().
  result = Inertia(version: version, title: title, id: id, entry: entry,
                   root: defaultRoot(), shared: shared)

proc withRoot*(ia: Inertia; root: RootTemplate): Inertia =
  ## Swap the HTML shell, the same way Router swaps a FaultRenderer. The
  ## template engine lands here.
  ia.root = root
  result = ia

proc withShared*(ia: Inertia; shared: seq[SharedProp]): Inertia =
  ## Replace the shared-prop set. Kept separate so inertia() stays one call.
  ia.shared = shared
  result = ia

proc shared*(name: string; write: SharedWriter): SharedProp =
  ## A shared prop computed per request: the writer sees the exchange, so
  ## auth and feature flags live here and page props stay page-specific.
  result = SharedProp(name: name, write: write)

template sharedValue*(name: string; value: untyped): SharedProp =
  ## A constant shared prop, captured once.
  block:
    let v = value
    SharedProp(name: name,
      write: proc (x: Exchange; b: JsonBuilder) {.closure.} =
        b.put(v))