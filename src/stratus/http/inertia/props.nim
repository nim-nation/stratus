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
    pmAlways    ## every load, even a partial one (except still wins)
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

  Page* = ref object
    ## A page under construction. page("Users/Index") is the only
    ## constructor; everything else chains.
    component*: string
    props*: seq[Prop]
    flashes*: seq[FlashEntry]
    errors*: seq[ErrorEntry]
    matches*: seq[MatchEntry]
    url*: string
    title*: string

# ------------------------------------------------------------ construction --

proc page*(component: string): Page =
  ## Start a page. The component name is what the client resolves.
  result = Page(component: component, props: @[], flashes: @[], errors: @[],
                matches: @[], url: "", title: "")

proc addProp*(p: Page; name: string; mode: PropMode; flags: PropFlags;
              write: PropWriter; group = "default"; expiresAt = 0): Page =
  ## The one insertion point. Every builder below funnels through it; use it
  ## directly only for a custom mode/flag combination.
  p.props.add Prop(name: name, mode: mode, flags: flags, group: group,
                   expiresAt: expiresAt, write: write)
  result = p

proc addMatch*(p: Page; prop, field: string): Page =
  ## Attach the key field used by matchPropsOn for a merged array. Empty
  ## field is ignored (plain append instead of an upsert).
  if field.len > 0:
    p.matches.add MatchEntry(prop: prop, field: field)
  result = p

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

proc mergeWriter*(p: Page; name: string; write: PropWriter;
                  matchOn = ""): Page =
  result = addMatch(addProp(p, name, pmPut, {pfMerge}, write), name, matchOn)

proc prependWriter*(p: Page; name: string; write: PropWriter): Page =
  p.addProp(name, pmPut, {pfPrepend}, write)

proc deepMergeWriter*(p: Page; name: string; write: PropWriter): Page =
  p.addProp(name, pmPut, {pfDeepMerge}, write)

proc onceWriter*(p: Page; name: string; write: PropWriter;
                 expiresAt = 0): Page =
  ## Sent once per client session. expiresAt is an absolute millisecond
  ## timestamp; 0 means no expiry.
  p.addProp(name, pmPut, {pfOnce}, write, "default", expiresAt)

proc flashWriter*(p: Page; name: string; write: PropWriter): Page =
  p.flashes.add FlashEntry(name: name, write: write)
  result = p

# ------------------------------------------------------------- value forms --

template put*(p: Page; name: string; value: untyped): Page =
  ## Included in full loads and in a partial load that asks for it.
  block:
    let v = value
    putWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v))

template always*(p: Page; name: string; value: untyped): Page =
  ## Included even in partial reloads (an except still wins).
  block:
    let v = value
    alwaysWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v))

template optional*(p: Page; name: string; value: untyped): Page =
  ## Only included when a partial reload names it.
  block:
    let v = value
    optionalWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v))

template merge*(p: Page; name: string; value: untyped;
                matchOn = ""): Page =
  ## The client appends the incoming array to the current one. matchOn (a
  ## field of the items) makes it a keyed upsert instead.
  block:
    let v = value
    mergeWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v), matchOn)

template prepend*(p: Page; name: string; value: untyped): Page =
  ## Like merge, newest items first.
  block:
    let v = value
    prependWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v))

template deepMerge*(p: Page; name: string; value: untyped): Page =
  ## Merge objects recursively.
  block:
    let v = value
    deepMergeWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v))

template once*(p: Page; name: string; value: untyped;
               expiresAt = 0): Page =
  ## Sent once per client session; later visits skip it when the client
  ## sends X-Inertia-Except-Once-Props.
  block:
    let v = value
    onceWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v), expiresAt)

template flash*(p: Page; name: string; value: untyped): Page =
  ## One-shot data for the next page, read from page.flash on the client.
  block:
    let v = value
    flashWriter(p, name, proc (b: JsonBuilder) {.closure.} = b.put(v))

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

proc propIndex*(p: Page; name: string): int =
  ## -1 when absent. Page props shadow shared props of the same name. Use it
  ## in tests/tooling; renderProps() is the only production caller.
  result = -1
  var i = 0
  while i < p.props.len:
    if p.props[i].name == name:
      return i
    inc i