## stratus/http/inertia/props — the page value and its prop builders.
##
## A Page is a ref object with chainable builders, exactly like Router: every
## method mutates and returns the same value. A prop stores a writer, never a
## value, so the JSON is produced once at respond time and a deferred prop is
## not computed when the client did not ask for it.
##
## The value-first methods (put, merge, ...) are templates on purpose.
## Nimony 0.6.5 cannot resolve an overloaded encoder for a generic T inside a
## closure, but a template expands at the call site, where the value's type is
## concrete. The result is the ergonomic call with a lazy writer: no per-prop
## JsonTree, no eager copy.

import std/json
import jot

type
  PropMode* = enum
    ## The inclusion rule. page.nim applies it; the builders below set it.
    pmPut       ## full loads, and partial loads that ask for it
    pmAlways    ## every load, even a partial one; survives except too
    pmOptional  ## only when a partial load explicitly asks for it
    pmDeferred  ## only when asked; announced in deferredProps otherwise

  PropFlag* = enum
    ## Client-side merge metadata. A flag never changes inclusion by itself;
    ## it tells the client how to combine this prop with the previous one.
    pfMerge
    pfPrepend
    pfDeepMerge
    pfOnce

  PropFlags* = set[PropFlag]

  PropWriter* = proc (b: JsonBuilder) {.closure.}
    ## Writes one JSON value into the page builder.

  Prop* = object
    name*: string
    mode*: PropMode
    flags*: PropFlags
    group*: string
    expiresAt*: int
    onceKey*: string
      ## The key the client uses to remember a once prop. Empty means name.
    fresh*: bool
      ## Fresh once props ignore X-Inertia-Except-Once-Props for this visit.
    matchOns*: seq[string]
      ## Fields used by matchPropsOn for a merged array. Each becomes
      ## "path.field" in the page metadata.
    mergePath*: string
      ## Override for the merge metadata path. Empty means name. A scroll
      ## prop uses "name.wrapper" because the array lives under the wrapper.
    write*: PropWriter

  FlashEntry* = object
    name*: string
    write*: PropWriter

  ErrorEntry* = object
    bag*: string
    field*: string
    message*: string

  MatchEntry* = object
    prop*: string
    field*: string

  LiveChannelKind* = enum
    lcPublic
    lcPrivate

  InertiaChannel* = object
    ## The page metadata's channel. `pulse/inertia` has its own LiveChannel
    ## type on purpose: the kernel module must not import pulse.
    kind*: LiveChannelKind
    name*: string

  InertiaListener* = object
    channel*: InertiaChannel
    events*: seq[string]

  LiveEntry* = object
    name*: string
    listeners*: seq[InertiaListener]
    throttle*: int

  ScrollMeta* = object
    ## Pagination state for an infinite-scroll prop. The has* flags decide
    ## whether a value is emitted: JsonNode is a cursor, not a nilable ref.
    pageName*: string
    currentPage*: JsonNode
    previousPage*: JsonNode
    nextPage*: JsonNode
    hasCurrent*: bool
    hasPrevious*: bool
    hasNext*: bool

  ScrollEntry* = object
    name*: string
    meta*: ScrollMeta

  Page* = ref object
    ## A page under construction. page("Users/Index") is the only
    ## constructor; everything else chains.
    component*: string
    props*: seq[Prop]
    flashes*: seq[FlashEntry]
    errors*: seq[ErrorEntry]
    matches*: seq[MatchEntry]
    lives*: seq[LiveEntry]
    scrolls*: seq[ScrollEntry]
    url*: string
    title*: string
    clearHistory*: bool
    encryptHistory*: bool
    preserveFragment*: bool
    preserveBigIntegers*: bool

# ------------------------------------------------------------ construction --

proc page*(component: string): Page =
  ## Start a page. The component name is what the client resolves.
  result = Page(component: component, props: @[], flashes: @[], errors: @[],
                matches: @[], lives: @[], scrolls: @[], url: "", title: "",
                clearHistory: false, encryptHistory: false,
                preserveFragment: false, preserveBigIntegers: false)

proc addProp*(p: Page; name: string; mode: PropMode; flags: PropFlags;
              write: PropWriter; group = "default"; expiresAt = 0;
              onceKey = ""; fresh = false; matchOns: seq[string] = @[];
              mergePath = ""): Page =
  ## The one insertion point. Every builder below funnels through it; use it
  ## directly only for a custom mode/flag combination.
  p.props.add Prop(name: name, mode: mode, flags: flags, group: group,
                   expiresAt: expiresAt, onceKey: onceKey, fresh: fresh,
                   matchOns: matchOns, mergePath: mergePath, write: write)
  result = p

proc addMatch*(p: Page; prop, field: string): Page =
  ## Attach the key field used by matchPropsOn for a merged array. Empty
  ## field is ignored (plain append instead of an upsert).
  if field.len > 0:
    p.matches.add MatchEntry(prop: prop, field: field)
  result = p

proc addMatches(p: Page; prop: string; fields: seq[string]): Page =
  result = p
  var i = 0
  while i < fields.len:
    discard addMatch(result, prop, fields[i])
    inc i

proc addLive*(p: Page; name: string; listeners: seq[InertiaListener];
              throttle = 0): Page =
  p.lives.add LiveEntry(name: name, listeners: listeners, throttle: throttle)
  result = p

proc addScroll*(p: Page; name: string; meta: ScrollMeta): Page =
  p.scrolls.add ScrollEntry(name: name, meta: meta)
  result = p

# ---------------------------------------------------------- live channels --

proc livePublic*(name: string): InertiaChannel =
  InertiaChannel(kind: lcPublic, name: name)

proc livePrivate*(name: string): InertiaChannel =
  InertiaChannel(kind: lcPrivate, name: name)

proc liveListener*(channel: InertiaChannel;
                   events: seq[string]): InertiaListener =
  InertiaListener(channel: channel, events: events)

proc pageValue*(n: int): JsonNode =
  var t = toJson(n)
  result = t.root

proc pageValue*(s: string): JsonNode =
  var t = toJson(s)
  result = t.root

proc scrollMeta*(pageName: string; current: int;
                 previous = -1; next = -1): ScrollMeta =
  ## Numeric pagination. A negative previous/next means "no page".
  var m = ScrollMeta(pageName: pageName, currentPage: pageValue(current),
                     hasCurrent: true)
  if previous >= 0:
    m.previousPage = pageValue(previous)
    m.hasPrevious = true
  if next >= 0:
    m.nextPage = pageValue(next)
    m.hasNext = true
  result = m

proc scrollMetaS*(pageName: string; current: string;
                  previous = ""; next = ""): ScrollMeta =
  ## Cursor pagination. An empty previous/next means "no page".
  var m = ScrollMeta(pageName: pageName, currentPage: pageValue(current),
                     hasCurrent: true)
  if previous.len > 0:
    m.previousPage = pageValue(previous)
    m.hasPrevious = true
  if next.len > 0:
    m.nextPage = pageValue(next)
    m.hasNext = true
  result = m

# ------------------------------------------------------------ writer forms --

proc putWriter*(p: Page; name: string; write: PropWriter): Page =
  p.addProp(name, pmPut, {}, write)

proc alwaysWriter*(p: Page; name: string; write: PropWriter): Page =
  p.addProp(name, pmAlways, {}, write)

proc optionalWriter*(p: Page; name: string; write: PropWriter): Page =
  p.addProp(name, pmOptional, {}, write)

proc deferred*(p: Page; name: string; write: PropWriter;
               group = "default"): Page =
  ## Not evaluated unless a partial reload asks for it. The writer is the
  ## whole point: it is what stays unexecuted.
  p.addProp(name, pmDeferred, {}, write, group)

proc deferredMerge*(p: Page; name: string; write: PropWriter;
                    group = "default"; matchOn = "";
                    matchOns: seq[string] = @[]): Page =
  ## A deferred prop the client appends to the current array when it lands.
  var fields = matchOns
  if matchOn.len > 0:
    fields.add matchOn
  p.addProp(name, pmDeferred, {pfMerge}, write, group, matchOns = fields)

proc deferredPrepend*(p: Page; name: string; write: PropWriter;
                      group = "default"; matchOn = "";
                      matchOns: seq[string] = @[]): Page =
  ## A deferred prop the client prepends when it lands.
  var fields = matchOns
  if matchOn.len > 0:
    fields.add matchOn
  p.addProp(name, pmDeferred, {pfPrepend}, write, group, matchOns = fields)

proc deferredDeepMerge*(p: Page; name: string; write: PropWriter;
                        group = "default"): Page =
  p.addProp(name, pmDeferred, {pfDeepMerge}, write, group)

proc deferredOnce*(p: Page; name: string; write: PropWriter;
                   group = "default"; expiresAt = 0; key = "";
                   fresh = false): Page =
  p.addProp(name, pmDeferred, {pfOnce}, write, group, expiresAt,
            onceKey = key, fresh = fresh)

proc mergeWriter*(p: Page; name: string; write: PropWriter;
                  matchOn = ""; matchOns: seq[string] = @[];
                  mergePath = ""): Page =
  var fields = matchOns
  if matchOn.len > 0:
    fields.add matchOn
  result = addMatches(addProp(p, name, pmPut, {pfMerge}, write,
                              matchOns = fields, mergePath = mergePath),
                      name, fields)

proc prependWriter*(p: Page; name: string; write: PropWriter;
                    matchOn = ""; matchOns: seq[string] = @[]): Page =
  var fields = matchOns
  if matchOn.len > 0:
    fields.add matchOn
  result = addMatches(addProp(p, name, pmPut, {pfPrepend}, write,
                              matchOns = fields),
                      name, fields)

proc deepMergeWriter*(p: Page; name: string; write: PropWriter;
                      matchOn = ""; matchOns: seq[string] = @[]): Page =
  var fields = matchOns
  if matchOn.len > 0:
    fields.add matchOn
  result = addMatches(addProp(p, name, pmPut, {pfDeepMerge}, write,
                              matchOns = fields),
                      name, fields)

proc onceWriter*(p: Page; name: string; write: PropWriter;
                 expiresAt = 0; key = ""; fresh = false): Page =
  ## Sent once per client session. expiresAt is an absolute millisecond
  ## timestamp; 0 means no expiry.
  p.addProp(name, pmPut, {pfOnce}, write, "default", expiresAt,
            onceKey = key, fresh = fresh)

proc flashWriter*(p: Page; name: string; write: PropWriter): Page =
  p.flashes.add FlashEntry(name: name, write: write)
  result = p

proc liveWriter*(p: Page; name: string; write: PropWriter;
                 listeners: seq[InertiaListener]; throttle = 0): Page =
  ## A normal prop plus live subscription metadata. The client subscribes
  ## to each channel/event pair and refreshes this prop when an envelope
  ## with a matching prop arrives.
  discard p.addLive(name, listeners, throttle)
  discard p.addProp(name, pmPut, {}, write)
  result = p

proc scrollWriter*(p: Page; name: string; write: PropWriter;
                   meta: ScrollMeta; wrapper = "data";
                   matchOn = ""; matchOns: seq[string] = @[]): Page =
  ## An infinite-scroll prop: the value is the paginated object, the merge
  ## path is `name.wrapper`, and `meta` drives page.scrollProps.
  var fields = matchOns
  if matchOn.len > 0:
    fields.add matchOn
  var path = name
  if wrapper.len > 0:
    path = name & "." & wrapper
  discard p.addScroll(name, meta)
  result = addMatches(addProp(p, name, pmPut, {pfMerge}, write,
                              matchOns = fields, mergePath = path),
                      name, fields)

# ------------------------------------------------------------- value forms --

template put*(p: Page; name: string; value: untyped): Page =
  ## Included in full loads and in a partial load that asks for it.
  block:
    let v = value
    putWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v))

template always*(p: Page; name: string; value: untyped): Page =
  ## Included even in partial reloads, including X-Inertia-Partial-Except.
  block:
    let v = value
    alwaysWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v))

template optional*(p: Page; name: string; value: untyped): Page =
  ## Only included when a partial reload names it.
  block:
    let v = value
    optionalWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v))

template merge*(p: Page; name: string; value: untyped;
                matchOn = ""; matchOns: seq[string] = @[]): Page =
  ## The client appends the incoming array to the current one. matchOn (a
  ## field of the items) makes it a keyed upsert instead.
  block:
    let v = value
    mergeWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v),
                matchOn, matchOns)

template prepend*(p: Page; name: string; value: untyped;
                  matchOn = ""; matchOns: seq[string] = @[]): Page =
  ## Like merge, newest items first.
  block:
    let v = value
    prependWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v),
                  matchOn, matchOns)

template deepMerge*(p: Page; name: string; value: untyped;
                    matchOn = ""; matchOns: seq[string] = @[]): Page =
  ## Merge objects recursively.
  block:
    let v = value
    deepMergeWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v),
                    matchOn, matchOns)

template once*(p: Page; name: string; value: untyped;
               expiresAt = 0; key = ""; fresh = false): Page =
  ## Sent once per client session; later visits skip it when the client
  ## sends X-Inertia-Except-Once-Props.
  block:
    let v = value
    onceWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v),
               expiresAt, key, fresh)

template flash*(p: Page; name: string; value: untyped): Page =
  ## One-shot data for the next page, read from page.flash on the client.
  block:
    let v = value
    flashWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v))

template live*(p: Page; name: string; value: untyped;
               listeners: seq[InertiaListener]; throttle = 0): Page =
  ## A prop plus live subscription metadata.
  block:
    let v = value
    liveWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v),
               listeners, throttle)

template scroll*(p: Page; name: string; value: untyped;
                 meta: ScrollMeta; wrapper = "data"; matchOn = "";
                 matchOns: seq[string] = @[]): Page =
  ## An infinite-scroll prop with its pagination metadata.
  block:
    let v = value
    scrollWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v),
                 meta, wrapper, matchOn, matchOns)

# ---------------------------------------------------------------- metadata --

proc error*(p: Page; field, message: string): Page =
  ## Add one validation message to the default bag.
  p.errors.add ErrorEntry(bag: "", field: field, message: message)
  result = p

proc errorIn*(p: Page; bag, field, message: string): Page =
  ## Add one validation message to a named bag. The client reads it through
  ## useForm().errors with errorBag, or from props.errors[bag].
  p.errors.add ErrorEntry(bag: bag, field: field, message: message)
  result = p

proc withTitle*(p: Page; title: string): Page =
  p.title = title
  result = p

proc withUrl*(p: Page; url: string): Page =
  p.url = url
  result = p

proc withClearHistory*(p: Page; value = true): Page =
  p.clearHistory = value
  result = p

proc withEncryptHistory*(p: Page; value = true): Page =
  p.encryptHistory = value
  result = p

proc withPreserveFragment*(p: Page; value = true): Page =
  p.preserveFragment = value
  result = p

proc withPreserveBigIntegers*(p: Page; value = true): Page =
  p.preserveBigIntegers = value
  result = p

proc propIndex*(p: Page; name: string): int =
  ## -1 when absent. Page props shadow shared props of the same name. Use it
  ## in tests/tooling; renderProps() is the only production caller.
  result = -1
  var i = 0
  while i < p.props.len:
    if p.props[i].name == name:
      return i
    inc i

proc liveIndex*(p: Page; name: string): int =
  result = -1
  var i = 0
  while i < p.lives.len:
    if p.lives[i].name == name:
      return i
    inc i

proc scrollIndex*(p: Page; name: string): int =
  result = -1
  var i = 0
  while i < p.scrolls.len:
    if p.scrolls[i].name == name:
      return i
    inc i
