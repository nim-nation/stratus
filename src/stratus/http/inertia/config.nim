## stratus/http/inertia/config — the adapter value and the HTML shell.
##
## The config is a plain value, not a graph entry. The middleware captures it
## at seal() and binds it into the request scope; the page terminal reads it
## from there. Handlers never receive the adapter: x.respond(p) is enough.
##
## The binding is vessel's LocalKey, the same mechanism a request would use
## for the current user or tenant. It is context, not a service.
##
## RootTemplate is a proc, not a string with placeholders. A template engine
## (static SSR) plugs in by rendering the same RootContext; the adapter never
## knows what produced the shell.

import std/[strutils, result]
import vessel
import ../assets
import ../exchange
import jot
import ./props

type
  RootContext* = object
    ## Everything a shell needs. pageJson is already script-safe.
    id*: string
    entry*: string
    title*: string
    url*: string
    pageJson*: string
    nonce*: string
    styles*: seq[string]
      ## Stylesheets the shell links, in order (the CSS the adapter serves).

  RootRenderer* = proc (ctx: RootContext): string {.closure.}

  RootTemplate* = ref object
    render*: RootRenderer

  SharedWriter* = proc (x: Exchange; b: JsonBuilder) {.closure.}

  FlashProvider* = proc (x: Exchange; b: JsonBuilder) {.closure.}
    ## Writes session flash into page.flash. The provider owns consuming it.

  ErrorsProvider* = proc (x: Exchange): seq[ErrorEntry] {.closure.}
    ## Adds session validation errors to props.errors.

  HistoryProvider* = proc (x: Exchange; p: Page) {.closure.}
    ## Sets clearHistory/encryptHistory/preserveFragment per request.

  SharedProp* = object
    ## A prop every page carries, evaluated per request.
    name*: string
    write*: SharedWriter
    always*: bool
      ## Shared props are normal props on partial reloads: they travel only
      ## when asked for. `sharedAlways` is the exception (auth flags, app
      ## name) that must survive only/except.

  Inertia* = ref object
    ## The adapter: version handshake, shell, title and shared props.
    version*: string
    title*: string
    id*: string
    entry*: string
    nonce*: string
    root*: RootTemplate
    ui*: Assets
      ## The built UI the adapter serves itself. Empty in dev (Vite serves).
    styles*: seq[string]
      ## The CSS of the served build (plus any explicit stylesheet).
    shared*: seq[SharedProp]
    errorComponent*: string
      ## The component a fault renders as a page. Empty disables the bridge
      ## and leaves the subtree's FaultRenderer in charge.
    encryptHistory*: bool
      ## Default for every page; a page can still set its own flag.
    preserveBigIntegers*: bool
      ## Serialize integers outside JavaScript's safe range as `$bigint`
      ## objects and announce it in the page object.
    flashProvider*: FlashProvider
    errorsProvider*: ErrorsProvider
    historyProvider*: HistoryProvider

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
    let nonceAttr =
      if ctx.nonce.len > 0: " nonce=\"" & escapeHtml(ctx.nonce) & "\""
      else: ""
    result = "<!doctype html>\n" &
      "<html lang=\"en\">\n" &
      "<head>\n" &
      "  <meta charset=\"utf-8\">\n" &
      "  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n" &
      "  <title>" & escapeHtml(ctx.title) & "</title>\n"
    var i = 0
    while i < ctx.styles.len:
      result.add "  <link rel=\"stylesheet\" href=\"" &
        escapeHtml(ctx.styles[i]) & "\">\n"
      inc i
    result.add "</head>\n" &
      "<body>\n" &
      "  <script data-page=\"" & escapeHtml(ctx.id) &
        "\" type=\"application/json\"" & nonceAttr & ">" & ctx.pageJson &
        "</script>\n" &
      "  <div id=\"" & escapeHtml(ctx.id) & "\"></div>\n" &
      "  <script type=\"module\" src=\"" & escapeHtml(ctx.entry) &
        "\"" & nonceAttr & "></script>\n" &
      "</body>\n" &
      "</html>\n")

proc noFlash(x: Exchange; b: JsonBuilder) {.closure.} =
  discard

proc noErrors(x: Exchange): seq[ErrorEntry] {.closure.} =
  result = @[]

proc noHistory(x: Exchange; p: Page) {.closure.} =
  discard

# ---------------------------------------------------------------- acceptor --

proc addStyle(links: var seq[string]; href: string) =
  ## The build's CSS comes first; an explicit stylesheet never repeats one.
  for s in links:
    if s == href:
      return
  links.add href

proc inertia*(version = ""; title = ""; id = "app";
              entry = "/src/views/app.tsx";
              shared: seq[SharedProp] = @[];
              errorComponent = "Error";
              nonce = "";
              encryptHistory = false;
              preserveBigIntegers = false;
              ui = "";
              styles: seq[string] = @[]): Inertia =
  ## Build the adapter.
  ## - version: the asset version the client echoes in X-Inertia-Version.
  ##   Empty disables the 409 handshake (fine for tests, not for assets).
  ## - title: the HTML <title> fallback when a page has no withTitle().
  ## - id: the mount element id used by the shell and the client.
  ## - entry: the module Vite serves (dev) or the built one (bundle).
  ## - shared: props every page carries (auth, app name, ...).
  ## - errorComponent: the component a fault renders as. Empty disables the
  ##   Inertia error-page bridge and leaves the subtree renderer in charge.
  ## - nonce: CSP nonce for the page script and the entry module.
  ## - encryptHistory/preserveBigIntegers: page defaults.
  ## - ui: the built Vite directory the adapter serves itself, e.g.
  ##   "ui-dist/assets". Absent means "the bundler serves it" (dev), so it
  ##   loads as an empty set instead of failing. The CSS it serves is linked
  ##   by the default shell: Vite extracts it and has no HTML to put it in.
  ## - styles: extra stylesheets, appended after the build's own.
  ## The default shell is defaultRoot(); replace it with withRoot().
  var build = Assets(items: @[], prefix: "/assets/", naming: nmVerbatim)
  if ui.len > 0:
    case assetsIn(ui, prefix = "/assets/", naming = nmVerbatim)
    of Ok(a):
      build = a
    of Err(e):
      discard   # a broken build dir is a deployment bug, not a page bug
  var links: seq[string] = @[]
  let built = build.stylesheets()
  for s in built:
    addStyle(links, s)
  for s in styles:
    addStyle(links, s)
  result = Inertia(version: version, title: title, id: id, entry: entry,
                   nonce: nonce, root: defaultRoot(), shared: shared,
                   errorComponent: errorComponent,
                   encryptHistory: encryptHistory,
                   preserveBigIntegers: preserveBigIntegers,
                   ui: build, styles: links,
                   flashProvider: noFlash, errorsProvider: noErrors,
                   historyProvider: noHistory)

proc withRoot*(ia: Inertia; root: RootTemplate): Inertia =
  ## Swap the HTML shell, the same way Router swaps a FaultRenderer. The
  ## template engine lands here.
  ia.root = root
  result = ia

proc withShared*(ia: Inertia; shared: seq[SharedProp]): Inertia =
  ## Replace (not append) the shared-prop set. Kept separate so inertia()
  ## stays one call; use it when the shared set is built conditionally.
  ia.shared = shared
  result = ia

proc withErrorPage*(ia: Inertia; component: string): Inertia =
  ## Swap the error component, the same way withRoot swaps the shell.
  ## An empty name disables the error-page bridge.
  ia.errorComponent = component
  result = ia

proc shared*(name: string; write: SharedWriter): SharedProp =
  ## A shared prop computed per request: the writer sees the exchange, so
  ## auth and feature flags live here and page props stay page-specific.
  result = SharedProp(name: name, write: write, always: false)

proc sharedAlways*(name: string; write: SharedWriter): SharedProp =
  ## A shared prop that is also included on partial reloads. Use it for
  ## data the client must have on every response (feature flags, the app
  ## name) instead of duplicating it as a page prop.
  result = SharedProp(name: name, write: write, always: true)

template sharedValue*(name: string; value: untyped): SharedProp =
  ## A constant shared prop, captured once at seal. Use shared() when the
  ## value depends on the request; use this for app name/version constants.
  block:
    let v = value
    SharedProp(name: name,
      write: proc (x: Exchange; b: JsonBuilder) {.closure.} =
        b.put(v),
      always: false)

template sharedAlwaysValue*(name: string; value: untyped): SharedProp =
  ## A constant shared prop that survives partial reloads.
  block:
    let v = value
    SharedProp(name: name,
      write: proc (x: Exchange; b: JsonBuilder) {.closure.} =
        b.put(v),
      always: true)
