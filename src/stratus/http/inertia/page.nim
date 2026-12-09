## stratus/http/inertia/page — props inclusion, the page object and the
## two representations of one page: JSON for an Inertia visit, HTML for a
## browser navigation.
##
## Everything is assembled in one place: the props object is built once with
## jot's JsonBuilder, the page object is one %* literal, and the result is
## serialized once. No per-prop strings, no intermediate documents.

import std/[json, result, strutils]
import vessel
import jot
import ../exchange
import ../types
import ../view
import ./request
import ./props
import ./config

type
  Rendered = object
    ## The props object plus the metadata the page object announces.
    props*: JsonNode
    shared*: seq[string]
    deferred*: seq[(string, seq[string])]
    merges*: seq[string]
    prepends*: seq[string]
    deeps*: seq[string]
    matches*: seq[string]
    onces*: seq[(string, string, int)]
    lives*: seq[(string, LiveEntry)]
    scrolls*: seq[(string, ScrollMeta, bool)]

# ----------------------------------------------------------------- helpers --

proc isPartial(info: RequestInfo; component: string): bool =
  ## A partial reload is a visit to the same component that names props.
  result = info.isInertia and info.component == component and
    (info.only.len > 0 or info.exceptData.len > 0 or info.reset.len > 0)

proc asked(info: RequestInfo; name: string): bool =
  ## Everything but the except list; an empty only list means all.
  if matchesExcept(info.exceptData, name):
    return false
  if info.only.len > 0 and not matchesOnly(info.only, name):
    return false
  result = true

proc explicitlyAsked(info: RequestInfo; name: string): bool =
  ## Optional and deferred props only travel when named in only.
  result = matchesOnly(info.only, name) and
    not matchesExcept(info.exceptData, name)

proc onceKeyOf(pr: Prop): string =
  if pr.onceKey.len > 0: result = pr.onceKey else: result = pr.name

proc propPath(pr: Prop): string =
  if pr.mergePath.len > 0: result = pr.mergePath else: result = pr.name

proc resetHit(info: RequestInfo; name: string): bool =
  ## A reset path resets the prop itself or a nested part of it.
  result = matchesOnly(info.reset, name)

proc included(pr: Prop; info: RequestInfo; partial: bool): bool =
  ## The one inclusion rule. The client sends headers; this decides.
  case pr.mode
  of pmAlways:
    ## Always survives both only and except, like AlwaysProp in Laravel,
    ## Phoenix and Django.
    result = true
  of pmPut:
    if partial:
      result = asked(info, pr.name)
    else:
      result = true
  of pmOptional, pmDeferred:
    ## Only a partial reload of this component can ask for them; a full
    ## load never computes a deferred or optional prop.
    result = partial and explicitlyAsked(info, pr.name)

proc skipCachedOnce(pr: Prop; info: RequestInfo; partial: bool): bool =
  ## The client sends the keys it already has. A fresh prop ignores that;
  ## an explicitly requested partial reload still returns it.
  if pfOnce notin pr.flags or pr.fresh:
    return false
  if not hasName(info.exceptOnce, onceKeyOf(pr)):
    return false
  if partial and explicitlyAsked(info, pr.name):
    return false
  result = true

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

proc writeErrors(b: JsonBuilder; errors: seq[ErrorEntry]; errorBag: string) =
  ## props.errors is flat for the default bag and nested for named bags.
  ## When the client sends X-Inertia-Error-Bag, the default bag is nested
  ## under that name, which is what useForm({ errorBag }) reads.
  b.objectStart()
  if errorBag.len == 0:
    var i = 0
    while i < errors.len:
      let e = errors[i]
      if e.bag.len == 0:
        b.field(e.field):
          b.put(e.message)
      inc i
  else:
    var bagEntries: seq[ErrorEntry] = @[]
    var i = 0
    while i < errors.len:
      let e = errors[i]
      if e.bag.len == 0 or e.bag == errorBag:
        bagEntries.add e
      inc i
    if bagEntries.len > 0:
      b.field(errorBag):
        b.objectStart()
        var k = 0
        while k < bagEntries.len:
          b.field(bagEntries[k].field):
            b.put(bagEntries[k].message)
          inc k
        b.objectEnd()

  var i = 0
  while i < errors.len:
    let e = errors[i]
    if e.bag.len > 0 and e.bag != errorBag and not bagSeenBefore(errors, i):
      b.field(e.bag):
        b.objectStart()
        var j = 0
        while j < errors.len:
          if errors[j].bag == e.bag:
            b.field(errors[j].field):
              b.put(errors[j].message)
          inc j
        b.objectEnd()
    inc i
  b.objectEnd()
# ------------------------------------------------------------------ nodes --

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

proc onceNode(onces: seq[(string, string, int)]): JsonNode =
  var b = initJsonBuilder()
  b.objectStart()
  var i = 0
  while i < onces.len:
    b.field(onces[i][0]):
      b.objectStart()
      b.field("prop"):
        b.put(onces[i][1])
      if onces[i][2] > 0:
        b.field("expiresAt"):
          b.put(onces[i][2])
      b.objectEnd()
    inc i
  b.objectEnd()
  result = b.finish()

proc flashNode(ia: Inertia; x: Exchange; p: Page): JsonNode =
  var b = initJsonBuilder()
  b.objectStart()
  if ia.flashProvider != nil:
    ia.flashProvider(x, b)
  var i = 0
  while i < p.flashes.len:
    b.field(p.flashes[i].name):
      p.flashes[i].write(b)
    inc i
  b.objectEnd()
  result = b.finish()

proc liveNode(entries: seq[(string, LiveEntry)]): JsonNode =
  var b = initJsonBuilder()
  b.objectStart()
  var i = 0
  while i < entries.len:
    let entry = entries[i][1]
    b.field(entries[i][0]):
      b.objectStart()
      b.field("listeners"):
        b.arrayStart()
        var j = 0
        while j < entry.listeners.len:
          let l = entry.listeners[j]
          b.objectStart()
          b.field("channel"):
            b.objectStart()
            b.field("type"):
              b.put(if l.channel.kind == lcPublic: "public" else: "private")
            b.field("name"):
              b.put(l.channel.name)
            b.objectEnd()
          b.field("events"):
            b.arrayStart()
            var e = 0
            while e < l.events.len:
              b.put(l.events[e])
              inc e
            b.arrayEnd()
          b.objectEnd()
          inc j
        b.arrayEnd()
      if entry.throttle > 0:
        b.field("throttle"):
          b.put(entry.throttle)
      b.objectEnd()
    inc i
  b.objectEnd()
  result = b.finish()

proc scrollNode(entries: seq[(string, ScrollMeta, bool)]): JsonNode =
  var b = initJsonBuilder()
  b.objectStart()
  var i = 0
  while i < entries.len:
    let meta = entries[i][1]
    b.field(entries[i][0]):
      b.objectStart()
      b.field("pageName"):
        b.put(meta.pageName)
      ## Core uses null, not a missing key, to mean "no page": an omitted
      ## nextPage becomes undefined and the infinite-scroll data manager
      ## keeps requesting the same page.
      b.field("currentPage"):
        if meta.hasCurrent:
          b.put(meta.currentPage)
        else:
          b.putNull()
      b.field("previousPage"):
        if meta.hasPrevious:
          b.put(meta.previousPage)
        else:
          b.putNull()
      b.field("nextPage"):
        if meta.hasNext:
          b.put(meta.nextPage)
        else:
          b.putNull()
      if entries[i][2]:
        b.field("reset"):
          b.put(true)
      b.objectEnd()
    inc i
  b.objectEnd()
  result = b.finish()

# ------------------------------------------------------------- dot props --

type
  PropsNode = ref object
    key: string
    value: JsonNode
    hasValue: bool
    children: seq[PropsNode]

proc childOf(node: PropsNode; key: string): PropsNode =
  var i = 0
  while i < node.children.len:
    if node.children[i].key == key:
      return node.children[i]
    inc i
  result = PropsNode(key: key, children: @[])
  node.children.add result

proc hasDotKeys(n: JsonNode): bool =
  if n.kind != JObject:
    return false
  for k, v in pairs(n):
    if k.contains('.'):
      return true
  result = false

proc buildNested(root: PropsNode; src: JsonNode) =
  for k, v in pairs(src):
    let parts = k.split('.')
    var cur = root
    var i = 0
    while i < parts.len - 1:
      cur = childOf(cur, parts[i])
      inc i
    let leaf = childOf(cur, parts[parts.len - 1])
    leaf.value = v
    leaf.hasValue = true

const MaxSafeInt = 9_007_199_254_740_991

proc emitValue(b: JsonBuilder; n: JsonNode; big: bool) =
  case n.kind
  of JNull:
    b.putNull()
  of JBool:
    b.put(getBool(n))
  of JInt:
    let v = getInt(n)
    if big and (v > MaxSafeInt or v < -MaxSafeInt):
      b.objectStart()
      b.field("$bigint"):
        b.put($v)
      b.objectEnd()
    else:
      b.put(v)
  of JFloat:
    b.put(getFloat(n))
  of JString:
    b.put(getStr(n))
  of JArray:
    b.arrayStart()
    for el in items(n):
      emitValue(b, el, big)
    b.arrayEnd()
  of JObject:
    b.objectStart()
    for k, v in pairs(n):
      b.field(k):
        emitValue(b, v, big)
    b.objectEnd()

proc emitNested(b: JsonBuilder; node: PropsNode; big: bool) =
  b.objectStart()
  var i = 0
  while i < node.children.len:
    let child = node.children[i]
    b.field(child.key):
      if child.hasValue:
        emitValue(b, child.value, big)
      else:
        emitNested(b, child, big)
    inc i
  b.objectEnd()

proc transformProps(props: JsonNode; big: bool): JsonNode =
  ## Dot keys are nested the same way the official adapters unpack them,
  ## and big integers become `$bigint` objects when the page asks for it.
  ## A flat page with safe integers keeps the builder's original tree.
  if not big and not hasDotKeys(props):
    return props
  let root = PropsNode(key: "", children: @[])
  buildNested(root, props)
  var b = initJsonBuilder()
  emitNested(b, root, big)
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
  var onces: seq[(string, string, int)] = @[]
  var lives: seq[(string, LiveEntry)] = @[]
  var scrolls: seq[(string, ScrollMeta, bool)] = @[]
  var shared: seq[string] = @[]

  var b = initJsonBuilder()
  b.objectStart()

  var si = 0
  while si < ia.shared.len:
    let sp = ia.shared[si]
    ## The client carries shared props forward on a partial reload; the
    ## server only sends the ones the request asks for. sharedAlways is the
    ## exception. The names travel every time so optimistic visits know
    ## which props are shared.
    shared.add sp.name
    if p.propIndex(sp.name) < 0:
      let sendShared = sp.always or not partial or asked(info, sp.name)
      if sendShared:
        b.field(sp.name):
          sp.write(x, b)
    inc si

  var i = 0
  while i < p.props.len:
    let pr = p.props[i]
    let skipOnce = skipCachedOnce(pr, info, partial)
    let inc = not skipOnce and included(pr, info, partial)
    let path = pr.name
    let metaPath = propPath(pr)
    let reset = resetHit(info, path)

    if inc:
      b.field(pr.name):
        pr.write(b)

      if liveIndex(p, pr.name) >= 0:
        lives.add (pr.name, p.lives[liveIndex(p, pr.name)])

      if scrollIndex(p, pr.name) >= 0:
        scrolls.add (pr.name, p.scrolls[scrollIndex(p, pr.name)].meta, reset)

    if pfOnce in pr.flags and (inc or skipOnce or
        (not partial and (pr.mode == pmDeferred or pr.mode == pmOptional))):
      onces.add (onceKeyOf(pr), pr.name, pr.expiresAt)

    if pr.mode == pmDeferred and not inc and not skipOnce:
      addDeferred(deferred, pr.group, pr.name)

    ## Merge metadata is announced even when a deferred/optional prop is
    ## excluded from a full load: the client must know how to combine the
    ## value when it arrives. A reset suppresses it.
    let metaAllowed = not reset and
      (inc or (not partial and (pr.mode == pmDeferred or pr.mode == pmOptional)))
    if metaAllowed and (pfMerge in pr.flags or pfPrepend in pr.flags or
                        pfDeepMerge in pr.flags):
      if pfDeepMerge in pr.flags:
        deeps.add metaPath
      elif pfPrepend in pr.flags:
        prepends.add metaPath
      elif pfMerge in pr.flags:
        if partial and info.scrollIntent == "prepend":
          prepends.add metaPath
        else:
          merges.add metaPath
      var m = 0
      while m < pr.matchOns.len:
        matches.add metaPath & "." & pr.matchOns[m]
        inc m

    inc i

  var allErrors: seq[ErrorEntry] = @[]
  var ei = 0
  while ei < p.errors.len:
    allErrors.add p.errors[ei]
    inc ei
  if ia.errorsProvider != nil:
    let extra = ia.errorsProvider(x)
    ei = 0
    while ei < extra.len:
      allErrors.add extra[ei]
      inc ei

  b.field("errors"):
    writeErrors(b, allErrors, info.errorBag)
  b.objectEnd()

  result = Rendered(props: b.finish(), shared: shared, deferred: deferred,
                    merges: merges, prepends: prepends, deeps: deeps,
                    matches: matches, onces: onces, lives: lives,
                    scrolls: scrolls)

# ------------------------------------------------------------ page object --

proc pageJson*(ia: Inertia; x: Exchange; p: Page; info: RequestInfo): string =
  ## The page object, one %* literal over already-built subtrees. Every key
  ## is always present: the shape is fixed, so tests and the client see the
  ## same document on a full load, a partial reload and a first paint.
  let rendered = renderProps(ia, x, p, info)
  let big = p.preserveBigIntegers or ia.preserveBigIntegers
  let props = transformProps(rendered.props, big)
  if ia.historyProvider != nil:
    ia.historyProvider(x, p)
  let doc = %*{
    "component": p.component,
    "props": props,
    "url": currentUrl(x, p.url),
    "version": ia.version,
    "flash": flashNode(ia, x, p),
    "rescuedProps": emptyArray(),
    "rememberedState": emptyObject(),
    "deferredProps": deferredNode(rendered.deferred),
    "mergeProps": stringArrayNode(rendered.merges),
    "prependProps": stringArrayNode(rendered.prepends),
    "deepMergeProps": stringArrayNode(rendered.deeps),
    "matchPropsOn": stringArrayNode(rendered.matches),
    "onceProps": onceNode(rendered.onces),
    "sharedProps": stringArrayNode(rendered.shared),
    "scrollProps": scrollNode(rendered.scrolls),
    "liveProps": liveNode(rendered.lives),
    "clearHistory": p.clearHistory,
    "encryptHistory": (p.encryptHistory or ia.encryptHistory),
    "preserveFragment": p.preserveFragment,
    "preserveBigIntegers": big
  }
  result = $doc

proc shellHtml*(ia: Inertia; x: Exchange; p: Page; body: string): string =
  ## The initial document. pageJson is made script-safe here, once.
  var ctx = RootContext(id: ia.id, entry: ia.entry,
                        title: (if p.title.len > 0: p.title else: ia.title),
                        url: currentUrl(x, p.url),
                        pageJson: scriptSafe(body),
                        nonce: ia.nonce, styles: ia.styles)
  result = ia.root.render(ctx)

proc pageView*(ia: Inertia; x: Exchange; p: Page; status = 200): View =
  ## One page, two representations, one status, as a value. The producer
  ## decides which representation this request wants; the terminal is always
  ## x.respond(view).
  let info = requestInfo(x)
  let body = pageJson(ia, x, p, info)
  if info.isInertia:
    result = representation(body, status = status)
    result = result.withHeader("X-Inertia", "true")
    result = result.withVary("X-Inertia")
  else:
    result = document(shellHtml(ia, x, p, body), status)
    result = result.withVary("X-Inertia")

proc pageResponse*(ia: Inertia; x: Exchange; p: Page; status = 200): Response =
  ## The Response form, kept for callers that already hold the adapter. It is
  ## exactly pageView(...).intoResponse().
  result = pageView(ia, x, p, status).intoResponse()

proc respondPage*(x: Exchange; ia: Inertia; p: Page; status = 200) =
  ## The pure terminal: an Inertia visit gets the page object; a browser
  ## navigation gets the shell with the same page embedded. status is
  ## preserved for both; errors are pages like any other.
  if p.component.len == 0:
    x.fail(internal("inertia: the page has no component"))
    return
  x.respond(pageView(ia, x, p, status))

proc respondPage*(x: Exchange; p: Page; status = 200) =
  ## The adapter-bound form, kept as an alias: respond(x, p) is the terminal.
  respond(x, p, status)

proc respond*(x: Exchange; p: Page; status = 200) =
  ## The canonical Inertia terminal: the same verb folio uses for a Doc. It
  ## reads the adapter the middleware bound into the request scope. A missing
  ## binding is a wiring error, not a request outcome.
  case x.scope.local(kInertia)
  of Ok(ia):
    respondPage(x, ia, p, status)
  of Err(e):
    x.fail(internal("inertia: adapter not bound; mount inertiaMiddleware(ia) (" &
                    $e & ")"))
