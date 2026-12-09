## stratus/http/exchange — the request/response exchange.
##
## No socket here: a Request is a value, so a handler can be driven in a test
## by building one. The HTTP adapter (serve.nim) is the only place that
## touches std/httpserver.

import std/[strutils, uri]
import std/http/httpmsg
import std/streamio
import std/ioring
import std/result
import std/threadpool
import vessel
import ./types

type
  Request* = object
    meth*: string
    methodTag*: TagId
    version*: string
    path*: string
    query*: string
    headers*: Headers
    body*: string
    peer*: string
      ## Remote address. Not populated by serve.nim yet; reserved for
      ## logging and access control.
    tooLarge*: bool
      ## Set by the server when the body exceeded Config.bodyLimit. The
      ## handler normally never sees this: serve.nim answers 413 first.

  Handler* = proc (x: Exchange) {.passive, closure.}
    ## The only callable shape the kernel stores. Void, because delay() cannot
    ## capture a return value (H3); the response goes into the exchange.

  UpgradeHandler* = nil proc (x: Exchange; fd: cint; rd: sink Reader;
                              wr: sink Writer) {.passive, closure.}
    ## The protocol behind an upgrade. It owns the streams from here on and
    ## runs until the upgraded session ends. `fd` is the connection's
    ## descriptor, valid until `takeStreams()`; it is for `dup(2)` and
    ## `shutdown(2)`, not for closing.

  Exchange* = ref object
    req*: Request
    params*: seq[(string, string)]
    scope*: Resolver
    deadline*: Deadline
    lane*: int
    resume*: Continuation
    pending*: Response
    answered*: bool
    matched*: bool
      ## True when the router matched a route (even if the handler answered
      ## a 404). False for an unmatched path, so a fallback can tell the
      ## router's 404 from one a handler chose.
    renderer*: FaultRenderer
    rendererSet*: bool
      ## True when this request's route or subtree mounted its own renderer.
      ## A fault bridge installed by a middleware must not overwrite it.
    tags*: HttpTags
    upgradeHook*: UpgradeHandler

  # Extractors are values that carry their own name. M3 turns them into the
  # multi-parameter sugar; M1 uses the direct get() form.
  Path*[T] = object
    name*: string
  Query*[T] = object
    name*: string
  Body* = object
    limit*: int
      ## Reserved for a future per-extractor limit. It is NOT enforced by
      ## get(x, Body) today: the server reads with Config.bodyLimit, so an
      ## oversized body becomes a 413 before the handler runs. Enforcing a
      ## smaller route-level limit needs a Result-returning extractor, not
      ## a getter with a side effect.

# --------------------------------------------------------------- faults --

type
  FaultRenderer* = ref object
    ## A value that turns a Fault into a Response. It receives the request,
    ## so the representation may depend on it (Accept, locale, protocol
    ## headers, a request id). Configuration lives in the closure it carries,
    ## so a renderer is replaceable by mounting. It is a value, not a bare
    ## closure alias: the config survives, the type is one representation,
    ## and no passive-proc temporary can lose it.
    fn: proc (x: Exchange; f: Fault): Response {.closure.}

func renderer*(fn: proc (x: Exchange; f: Fault): Response {.closure.}): FaultRenderer =
  FaultRenderer(fn: fn)

proc render*(r: FaultRenderer; x: Exchange; f: Fault): Response =
  r.fn(x, f)

proc escapeJson(s: string): string =
  result = ""
  var i = 0
  while i < s.len:
    let c = s[i]
    case c
    of '"': result.add "\\\""
    of '\\': result.add "\\\\"
    of '\n': result.add "\\n"
    of '\r': result.add "\\r"
    of '\t': result.add "\\t"
    else: result.add c
    inc i

proc q(s: string): string =
  result = "\"" & escapeJson(s) & "\""

proc field(name, value: string): string =
  result = q(name) & ":" & q(value)

proc numField(name: string; n: int): string =
  result = q(name) & ":" & $n

proc responseDetail(f: Fault): string =
  ## The detail that is safe to put in a response. detailOf() is the raw
  ## value for logs and tests; an Internal fault carries a trace that must
  ## never reach a client.
  case f.kind
  of Internal: ""
  else: detailOf(f)

func problemJson*(): FaultRenderer =
  ## RFC 9457. The default for an API subtree, and replaceable: nothing in
  ## the kernel knows this format. An Internal fault omits detail: the trace
  ## is for the log, not the client.
  result = renderer(proc (x: Exchange; f: Fault): Response {.closure.} =
    let status = statusOf(f)
    let detail = responseDetail(f)
    var body = "{" & field("type", "about:blank") & "," &
               field("title", titleOf(f)) & "," &
               numField("status", status)
    if detail.len > 0:
      body.add("," & field("detail", detail))
    body.add("}")
    result = json(body, status)
    result.setHeader("Content-Type", "application/problem+json"))

func faultText*(): FaultRenderer =
  ## The same Fault, another representation. Used by /internal in the example.
  ## Like problemJson, it drops the detail of an Internal fault.
  result = renderer(proc (x: Exchange; f: Fault): Response {.closure.} =
    let detail = responseDetail(f)
    if detail.len > 0:
      result = text(titleOf(f) & ": " & detail, statusOf(f))
    else:
      result = text(titleOf(f), statusOf(f)))

proc newExchange*(req: Request; scope: Resolver; tags: HttpTags;
                  deadline: Deadline = never; lane = -1): Exchange =
  result = Exchange(
    req: req,
    params: @[],
    scope: scope,
    deadline: deadline,
    lane: lane,
    pending: empty(),
    answered: false,
    renderer: problemJson(),
    rendererSet: false,
    tags: tags)

# ------------------------------------------------------------- answering --

proc respond*(x: Exchange; r: sink Response) =
  ## First answer wins. The kernel never sends two responses; a handler that
  ## tries is ignored rather than allowed to corrupt the stream.
  ##
  ## Headers already staged on `pending` survive the answer: `setCookie`
  ## before `respond` must not be lost. The pending body is replaced;
  ## only its headers are merged.
  if x.answered: return
  var res = r
  var i = 0
  while i < x.pending.headers.len:
    res.headers.add(x.pending.headers[i].name, x.pending.headers[i].value)
    inc i
  x.pending = res
  x.answered = true

proc respond*[T: IntoResponse](x: Exchange; v: T) =
  x.respond(v.intoResponse())

proc fail*(x: Exchange; f: Fault) =
  ## Render through the renderer mounted for this request. A renderer that
  ## fails must not take the connection down: the fallback is a plain 500,
  ## still exactly one response.
  if x.answered: return
  var r: Response
  try:
    r = x.renderer.render(x, f)
  except:
    r = text("Internal Server Error", 500)
  x.respond(r)

proc respond*[T: IntoResponse](x: Exchange; r: Result[T, Fault]) =
  ## Interpret a Result at the HTTP boundary: Ok becomes a value, Err becomes
  ## a Fault. The Exchange is the subject: the HTTP layer answers.
  case r
  of Ok(v): x.respond(v)
  of Err(f): x.fail(f)

proc isAnswered*(x: Exchange): bool =
  result = x.answered

proc onUpgrade*(x: Exchange; h: UpgradeHandler) =
  ## Registers the handler that runs after the 101 and owns the streams.
  ## `respond(upgrade(...))` must come first; the handler is the terminal of
  ## the upgrade, not a second response.
  x.upgradeHook = h

# ----------------------------------------------------------- request data --

proc methodName*(x: Exchange): string =
  ## Materialised only when needed (404 body, logs). Real requests carry the
  ## TagId; tests carry the string.
  if x.req.meth.len > 0:
    result = x.req.meth
  elif x.req.methodTag.uint32 != 0'u32:
    result = x.tags.name(x.req.methodTag)
  else:
    result = ""

proc header*(x: Exchange; name: string): string =
  result = x.req.headers.get(name)

proc headerAll*(x: Exchange; name: string): seq[string] =
  ## Every value for `name`; used by cookies when a client sends more than
  ## one `Cookie` header.
  result = x.req.headers.getAll(name)

proc pathParam*(x: Exchange; name: string): string =
  var i = 0
  while i < x.params.len:
    if x.params[i][0] == name:
      return x.params[i][1]
    inc i
  result = ""

proc pathInt*(x: Exchange; name: string): int =
  let s = x.pathParam(name)
  try:
    result = parseInt(s)
  except:
    result = -1

proc queryParam*(x: Exchange; name: string): string =
  let parts = x.req.query.split('&')
  var i = 0
  while i < parts.len:
    let kv = parts[i].split('=', maxsplit = 1)
    if kv.len == 2 and kv[0] == name:
      try:
        return decodeUrl(kv[1])
      except:
        return kv[1]
    inc i
  result = ""

proc bodyText*(x: Exchange): string =
  ## The request body as text. The server already enforced Config.bodyLimit
  ## while reading it; Body.limit is not applied here (see the field note).
  result = x.req.body

# ------------------------------------------------------------- extractors --

proc get*(x: Exchange; p: Path[int]): int =
  result = x.pathInt(p.name)

proc get*(x: Exchange; p: Path[string]): string =
  result = x.pathParam(p.name)

proc get*(x: Exchange; p: Query[int]): int =
  let s = x.queryParam(p.name)
  try:
    result = parseInt(s)
  except:
    result = -1

proc get*(x: Exchange; p: Query[string]): string =
  result = x.queryParam(p.name)

proc get*(x: Exchange; p: Body): string =
  result = x.bodyText()

proc get*(p: Path[int]; x: Exchange): int = x.get(p)
proc get*(p: Path[string]; x: Exchange): string = x.get(p)
proc get*(p: Query[int]; x: Exchange): int = x.get(p)
proc get*(p: Query[string]; x: Exchange): string = x.get(p)
proc get*(p: Body; x: Exchange): string = x.get(p)

# --------------------------------------------------------------- the seam --

proc runStep(h: Handler; x: Exchange) {.passive.} =
  ## A named, void, non-raising wrapper. delay() only accepts that shape.
  h(x)
  submit(x.resume)

proc call*(h: Handler; x: Exchange) {.passive.} =
  ## Hand the handler to the pool and park this lane until it finishes.
  ## The child must resume on the same lane: delay() is thread-affine.
  x.resume = delay()
  submit(delay(runStep(h, x)), x.lane)
  suspend()
