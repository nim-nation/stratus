## stratus/http/inertia/page — props inclusion, the page object and the
## two representations of one page: JSON for an Inertia visit, HTML for a
## browser navigation.
##
## Everything is assembled in one place: the props object is built once with
## jot's JsonBuilder, the page object is one %* literal, and the result is
## serialized once. No per-prop strings, no intermediate documents.

import std/[json, result]
import vessel
import jot
import ../exchange
import ../types
import ./request
import ./props
import ./config

type
  Rendered = object
    ## The props object plus the metadata the page object announces.
    props*: JsonNode
    deferred*: seq[(string, seq[string])]
    merges*: seq[string]
    prepends*: seq[string]
    deeps*: seq[string]
    matches*: seq[string]
    onces*: seq[(string, int)]

# ----------------------------------------------------------------- helpers --

proc hasName(names: seq[string]; name: string): bool =
  var i = 0
  while i < names.len:
    if names[i] == name:
      return true
    inc i
  result = false

proc isPartial(info: RequestInfo; component: string): bool =
  ## A partial reload is a visit to the same component that names props.
  result = info.isInertia and info.component == component and
    (info.only.len > 0 or info.exceptData.len > 0 or info.reset.len > 0)

proc asked(info: RequestInfo; name: string): bool =
  ## Everything but the except list; an empty only list means all.
  if hasName(info.exceptData, name):
    return false
  if info.only.len > 0 and not hasName(info.only, name):
    return false
  result = true

proc explicitlyAsked(info: RequestInfo; name: string): bool =
  ## Optional and deferred props only travel when named in only.
  result = hasName(info.only, name) and not hasName(info.exceptData, name)

proc included(pr: Prop; info: RequestInfo; partial: bool): bool =
  ## The one inclusion rule. The client sends headers; this decides.
  if pfOnce in pr.flags and hasName(info.exceptOnce, pr.name):
    return false
  case pr.mode
  of pmAlways:
    result = not hasName(info.exceptData, pr.name)
  of pmPut:
    if partial:
      result = asked(info, pr.name)
    else:
      result = true
  of pmOptional, pmDeferred:
    ## Only a partial reload of this component can ask for them; a full
    ## load never computes a deferred or optional prop.
    result = partial and explicitlyAsked(info, pr.name)

proc addDeferred(groups: var seq[(string, seq[string])]; group, name: string) =
  var i = 0
  while i < groups.len:
    if groups[i][0] == group:
      groups[i][1].add name
      return
    inc i
  var fresh: seq[string] = @[name]
  groups.add (group, fresh)

proc bagSeenBefore(errors: seq[ErrorEntry]; at: int): bool =
  var i = 0
  while i < at:
    if errors[i].bag == errors[at].bag:
      return true
    inc i
  result = false

proc writeErrors(b: JsonBuilder; p: Page) =
  ## props.errors is flat for the default bag and nested for named bags,
  ## which is what the client reads with useForm().errors and errorBag.
  b.objectStart()
  var i = 0
  while i < p.errors.len:
    let e = p.errors[i]
    if e.bag.len == 0:
      b.field(e.field):
        b.put(e.message)
    inc i
  i = 0
  while i < p.errors.len:
    let e = p.errors[i]
    if e.bag.len > 0 and not bagSeenBefore(p.errors, i):
      b.field(e.bag):
        b.objectStart()
        var j = 0
        while j < p.errors.len:
          if p.errors[j].bag == e.bag:
            b.field(p.errors[j].field):
              b.put(p.errors[j].message)
          inc j
        b.objectEnd()
    inc i
  b.objectEnd()

proc emptyObject(): JsonNode =
  var b = initJsonBuilder()
  b.objectStart()
  b.objectEnd()
  result = b.finish()

proc emptyArray(): JsonNode =
  var b = initJsonBuilder()
  b.arrayStart()
  b.arrayEnd()
  result = b.finish()

proc stringArrayNode(items: seq[string]): JsonNode =
  var b = initJsonBuilder()
  b.arrayStart()
  var i = 0
  while i < items.len:
    b.put(items[i])
    inc i
  b.arrayEnd()
  result = b.finish()

proc deferredNode(groups: seq[(string, seq[string])]): JsonNode =
  var b = initJsonBuilder()
  b.objectStart()
  var i = 0
  while i < groups.len:
    b.field(groups[i][0]):
      b.arrayStart()
      let names = groups[i][1]
      var j = 0
      while j < names.len:
        b.put(names[j])
        inc j
      b.arrayEnd()
    inc i
  b.objectEnd()
  result = b.finish()

proc onceNode(onces: seq[(string, int)]): JsonNode =
  var b = initJsonBuilder()
  b.objectStart()
  var i = 0
  while i < onces.len:
    b.field(onces[i][0]):
      b.objectStart()
      b.field("prop"):
        b.put(onces[i][0])
      if onces[i][1] > 0:
        b.field("expiresAt"):
          b.put(onces[i][1])
      b.objectEnd()
    inc i
  b.objectEnd()
  result = b.finish()

proc flashNode(p: Page): JsonNode =
  var b = initJsonBuilder()
  b.objectStart()
  var i = 0
  while i < p.flashes.len:
    b.field(p.flashes[i].name):
      p.flashes[i].write(b)
    inc i
  b.objectEnd()
  result = b.finish()

# ------------------------------------------------------------------- props --

proc renderProps(ia: Inertia; x: Exchange; p: Page;
                  info: RequestInfo): Rendered =
  ## One pass: shared props first (page props shadow them by name), then the
  ## page props the request includes, then errors. Deferred props that stay
  ## out are only announced; their writers never run.
  let partial = isPartial(info, p.component)
  var deferred: seq[(string, seq[string])] = @[]
  var merges: seq[string] = @[]
  var prepends: seq[string] = @[]
  var deeps: seq[string] = @[]
  var matches: seq[string] = @[]
  var onces: seq[(string, int)] = @[]

  var b = initJsonBuilder()
  b.objectStart()

  var si = 0
  while si < ia.shared.len:
    let sp = ia.shared[si]
    if p.propIndex(sp.name) < 0:
      b.field(sp.name):
        sp.write(x, b)
    inc si

  var i = 0
  while i < p.props.len:
    let pr = p.props[i]
    if included(pr, info, partial):
      b.field(pr.name):
        pr.write(b)
      if pfMerge in pr.flags:
        merges.add pr.name
        var mi = 0
        while mi < p.matches.len:
          if p.matches[mi].prop == pr.name:
            matches.add pr.name & "." & p.matches[mi].field
          inc mi
      if pfPrepend in pr.flags:
        prepends.add pr.name
      if pfDeepMerge in pr.flags:
        deeps.add pr.name
      if pfOnce in pr.flags:
        onces.add (pr.name, pr.expiresAt)
    elif pr.mode == pmDeferred:
      addDeferred(deferred, pr.group, pr.name)
    inc i

  b.field("errors"):
    writeErrors(b, p)
  b.objectEnd()

  result = Rendered(props: b.finish(), deferred: deferred, merges: merges,
                    prepends: prepends, deeps: deeps, matches: matches,
                    onces: onces)

# ------------------------------------------------------------ page object --

proc pageJson*(ia: Inertia; x: Exchange; p: Page; info: RequestInfo): string =
  ## The page object, one %* literal over already-built subtrees. Every key
  ## is always present: the shape is fixed, so tests and the client see the
  ## same document on a full load, a partial reload and a first paint.
  let rendered = renderProps(ia, x, p, info)
  let doc = %*{
    "component": p.component,
    "props": rendered.props,
    "url": currentUrl(x, p.url),
    "version": ia.version,
    "flash": flashNode(p),
    "rescuedProps": emptyArray(),
    "rememberedState": emptyObject(),
    "deferredProps": deferredNode(rendered.deferred),
    "mergeProps": stringArrayNode(rendered.merges),
    "prependProps": stringArrayNode(rendered.prepends),
    "deepMergeProps": stringArrayNode(rendered.deeps),
    "matchPropsOn": stringArrayNode(rendered.matches),
    "onceProps": onceNode(rendered.onces)
  }
  result = $doc

proc shellHtml*(ia: Inertia; x: Exchange; p: Page; body: string): string =
  ## The initial document. pageJson is made script-safe here, once.
  var ctx = RootContext(id: ia.id, entry: ia.entry,
                        title: (if p.title.len > 0: p.title else: ia.title),
                        url: currentUrl(x, p.url),
                        pageJson: scriptSafe(body))
  result = ia.root.render(ctx)

proc pageResponse*(ia: Inertia; x: Exchange; p: Page; status = 200): Response =
  ## One page, two representations, one status. The fault renderer uses this
  ## directly; respondPage is the exchange-first wrapper around it.
  let info = requestInfo(x)
  let body = pageJson(ia, x, p, info)
  if info.isInertia:
    result = json(body, status)
    result.headers.setHeader("X-Inertia", "true")
  else:
    result = text(shellHtml(ia, x, p, body), status)
    result.headers.setHeader("Content-Type", "text/html; charset=utf-8")
  addVary(result)

proc respondPage*(x: Exchange; ia: Inertia; p: Page; status = 200) =
  ## The pure terminal: an Inertia visit gets JSON; a browser navigation gets
  ## the shell with the same page object embedded. status is preserved for
  ## both; errors are pages like any other. Tests and code that already holds
  ## the adapter use this form.
  if p.component.len == 0:
    x.fail(internal("inertia: the page has no component"))
    return
  x.respond(pageResponse(ia, x, p, status))

proc respondPage*(x: Exchange; p: Page; status = 200) =
  ## The handler terminal. It reads the adapter the middleware bound into the
  ## request scope, then delegates to the pure form. This mirrors x.fail(f):
  ## the handler supplies the value, the mounted middleware supplies the
  ## renderer. A missing binding is a wiring error, not a request outcome.
  case x.scope.local(kInertia)
  of Ok(ia):
    respondPage(x, ia, p, status)
  of Err(e):
    x.fail(internal("inertia: adapter not bound; mount inertiaMiddleware(ia) (" &
                    $e & ")"))
