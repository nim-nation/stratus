## stratus/http/types — the values the framework moves around.
##
## No sockets, no router, no DI. Everything here is a plain value: a handler
## can be tested by comparing a Response, and a Fault has no status until a
## renderer gives it one.

import std/[streamio, strutils]

# --------------------------------------------------------------- headers --

type
  Header* = object
    name*: string
    value*: string

  Headers* = seq[Header]

proc add*(h: var Headers; name, value: string) =
  h.add Header(name: name, value: value)

proc get*(h: Headers; name: string): string =
  ## Case-insensitive, first match. Header names are ASCII by definition.
  var i = 0
  while i < h.len:
    if cmpIgnoreCase(h[i].name, name) == 0:
      return h[i].value
    inc i
  result = ""

proc has*(h: Headers; name: string): bool =
  result = h.get(name).len > 0

proc setHeader*(h: var Headers; name, value: string) =
  ## Replace the first header with this name, or append it.
  var i = 0
  while i < h.len:
    if cmpIgnoreCase(h[i].name, name) == 0:
      h[i].value = value
      return
    inc i
  h.add(name, value)

proc setHeader*(r: var Response; name, value: string) =
  ## Same, for the response's header block.
  r.headers.setHeader(name, value)

# -------------------------------------------------------------- response --

type
  BodyKind* = enum
    bkEmpty
    bkBytes
    bkStream
    bkUpgrade

  Response* = object
    ## A response is a value. Streaming is a Reader, not a callback, so a
    ## middleware that transforms a body wraps the Reader.
    status*: int
    headers*: Headers
    case body*: BodyKind
    of bkEmpty:
      discard
    of bkBytes:
      data*: string
    of bkStream:
      src*: Reader
    of bkUpgrade:
      proto*: string

proc empty*(status = 204): Response =
  Response(status: status, headers: newSeq[Header](), body: bkEmpty)

proc text*(s: string; status = 200): Response =
  result = Response(status: status, headers: newSeq[Header](), body: bkBytes, data: s)
  result.headers.add("Content-Type", "text/plain; charset=utf-8")

proc json*(s: string; status = 200): Response =
  result = Response(status: status, headers: newSeq[Header](), body: bkBytes, data: s)
  result.headers.add("Content-Type", "application/json; charset=utf-8")

proc stream*(r: sink Reader; status = 200; contentType = "application/octet-stream"): Response =
  result = Response(status: status, headers: newSeq[Header](), body: bkStream, src: r)
  result.headers.add("Content-Type", contentType)

proc upgrade*(proto: string): Response =
  result = Response(status: 101, headers: newSeq[Header](), body: bkUpgrade, proto: proto)

proc redirect*(location: string; status = 303): Response =
  ## A redirect is a value: no body, a Location. 303 is the status Inertia
  ## wants after a non-GET visit, because the browser then follows with GET.
  result = empty(status)
  result.headers.setHeader("Location", location)

proc withHeader*(r: sink Response; name, value: string): Response =
  result = r
  result.headers.add(name, value)

# ----------------------------------------------------------------- fault --

type
  FaultKind* = enum
    NotFound
    Unauthenticated
    Forbidden
    Invalid
    Conflict
    TooMany
    TooLarge
    Internal

  Fault* = object
    ## What went wrong, not how to say it. The status and the body belong to
    ## a FaultRenderer, chosen by mounting.
    case kind*: FaultKind
    of NotFound:
      what*: string
    of Unauthenticated:
      reason*: string
    of Forbidden:
      rule*: string
    of Invalid:
      field*: string
      why*: string
    of Conflict:
      detail*: string
    of TooMany:
      retryAfterMs*: int
    of TooLarge:
      limit*: int
    of Internal:
      trace*: string

  FaultRenderer* = ref object
    ## A value that turns a Fault into a Response. Configuration lives in the
    ## closure it carries, so a renderer is replaceable by mounting. It is a
    ## value, not a bare closure alias: the config survives, the type is one
    ## representation, and no passive-proc temporary can lose it.
    fn: proc (f: Fault): Response {.closure.}

func renderer*(fn: proc (f: Fault): Response {.closure.}): FaultRenderer =
  FaultRenderer(fn: fn)

proc render*(r: FaultRenderer; f: Fault): Response =
  r.fn(f)

proc notFound*(what: string): Fault =
  Fault(kind: NotFound, what: what)

proc unauthenticated*(reason: string): Fault =
  Fault(kind: Unauthenticated, reason: reason)

proc forbidden*(rule: string): Fault =
  Fault(kind: Forbidden, rule: rule)

proc invalid*(field, why: string): Fault =
  Fault(kind: Invalid, field: field, why: why)

proc conflict*(detail: string): Fault =
  Fault(kind: Conflict, detail: detail)

proc tooMany*(retryAfterMs: int): Fault =
  Fault(kind: TooMany, retryAfterMs: retryAfterMs)

proc tooLarge*(limit: int): Fault =
  Fault(kind: TooLarge, limit: limit)

proc internal*(trace: string): Fault =
  Fault(kind: Internal, trace: trace)

proc statusOf*(f: Fault): int =
  case f.kind
  of NotFound: 404
  of Unauthenticated: 401
  of Forbidden: 403
  of Invalid: 422
  of Conflict: 409
  of TooMany: 429
  of TooLarge: 413
  of Internal: 500

proc titleOf*(f: Fault): string =
  case f.kind
  of NotFound: "Not Found"
  of Unauthenticated: "Unauthenticated"
  of Forbidden: "Forbidden"
  of Invalid: "Invalid"
  of Conflict: "Conflict"
  of TooMany: "Too Many Requests"
  of TooLarge: "Payload Too Large"
  of Internal: "Internal Server Error"

proc detailOf*(f: Fault): string =
  case f.kind
  of NotFound: f.what
  of Unauthenticated: f.reason
  of Forbidden: f.rule
  of Invalid: f.field & ": " & f.why
  of Conflict: f.detail
  of TooMany: "retry after " & $f.retryAfterMs & "ms"
  of TooLarge: "body exceeds " & $f.limit & " bytes"
  of Internal: f.trace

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

proc problemJson*(): FaultRenderer =
  ## RFC 9457. The default for an API subtree, and replaceable: nothing in
  ## the kernel knows this format.
  result = renderer(proc (f: Fault): Response {.closure.} =
    let status = statusOf(f)
    let body = "{" & field("type", "about:blank") & "," &
               field("title", titleOf(f)) & "," &
               numField("status", status) & "," &
               field("detail", detailOf(f)) & "}"
    result = json(body, status)
    result.setHeader("Content-Type", "application/problem+json"))

proc faultText*(): FaultRenderer =
  ## The same Fault, another representation. Used by /internal in the example.
  result = renderer(proc (f: Fault): Response {.closure.} =
    result = text(titleOf(f) & ": " & detailOf(f), statusOf(f)))

# --------------------------------------------------------- into response --

type IntoResponse* = concept
  ## Pure: a value becomes a Response. No exchange, no socket, no suspension.
  proc intoResponse(v: Self): Response

proc intoResponse*(s: string): Response =
  text(s)

proc intoResponse*(b: bool): Response =
  if b: json("true") else: json("false")

proc intoResponse*(n: int): Response =
  text($n)
