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
  ## Whether the header is present, even when its value is empty.
  var i = 0
  while i < h.len:
    if cmpIgnoreCase(h[i].name, name) == 0:
      return true
    inc i
  result = false

func getAll*(h: Headers; name: string): seq[string] =
  ## Every value for `name`, in header order. A response may carry more than
  ## one `Set-Cookie`; a request may carry more than one `Cookie`.
  result = @[]
  var i = 0
  while i < h.len:
    if cmpIgnoreCase(h[i].name, name) == 0:
      result.add h[i].value
    inc i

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

proc removeHeader*(h: var Headers; name: string) =
  ## Drop the first header with this name. Used when a redirect becomes a
  ## protocol response and the original Location must not travel twice.
  var i = 0
  while i < h.len:
    if cmpIgnoreCase(h[i].name, name) == 0:
      h.delete(i)
      return
    inc i

proc removeHeader*(r: var Response; name: string) =
  r.headers.removeHeader(name)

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
  ## No body. Use it for 204/304 and for redirects that need only headers.
  ## Do not use text("") when the status must not carry a body.
  Response(status: status, headers: newSeq[Header](), body: bkEmpty)

proc text*(s: string; status = 200): Response =
  ## A UTF-8 text body with the text/plain content type.
  result = Response(status: status, headers: newSeq[Header](), body: bkBytes, data: s)
  result.headers.add("Content-Type", "text/plain; charset=utf-8")

proc json*(s: string; status = 200): Response =
  ## A pre-serialized JSON body. The kernel does not encode: use
  ## respondJson for values, or serialize with jot/std/json first.
  result = Response(status: status, headers: newSeq[Header](), body: bkBytes, data: s)
  result.headers.add("Content-Type", "application/json; charset=utf-8")

proc stream*(r: sink Reader; status = 200; contentType = "application/octet-stream"): Response =
  ## A streamed body. Reader is move-only, so a middleware that transforms
  ## the body must wrap the Reader instead of copying it. Prefer text/json
  ## for small in-memory bodies; use stream for large or unknown sizes.
  result = Response(status: status, headers: newSeq[Header](), body: bkStream, src: r)
  result.headers.add("Content-Type", contentType)

proc upgrade*(proto: string): Response =
  ## 101 Switching Protocols. After the head is written, serve.nim hands the
  ## raw connection streams to `x.onUpgrade(hook)` (`takeStreams`); the hook
  ## owns `rd`/`wr` (see tests/test_upgrade.nim). This is a raw transport, not
  ## a complete WebSocket: there is no framing or Sec-WebSocket-Accept hash.
  result = Response(status: 101, headers: newSeq[Header](), body: bkUpgrade, proto: proto)

proc redirect*(location: string; status = 303): Response =
  ## A redirect is a value: no body, a Location. 303 is the status Inertia
  ## wants after a non-GET visit, because the browser then follows with GET.
  result = empty(status)
  result.headers.setHeader("Location", location)

proc withHeader*(r: sink Response; name, value: string): Response =
  ## APPEND a header. Use setHeader when the name may already exist and must
  ## be replaced; withHeader is for adding a new token/field.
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
  ## The raw detail. For Internal this is the trace string and may contain
  ## a secret; use it for logs/tests, never directly in a response. The
  ## default renderers use a safe detail for Internal.
  case f.kind
  of NotFound: f.what
  of Unauthenticated: f.reason
  of Forbidden: f.rule
  of Invalid: f.field & ": " & f.why
  of Conflict: f.detail
  of TooMany: "retry after " & $f.retryAfterMs & "ms"
  of TooLarge: "body exceeds " & $f.limit & " bytes"
  of Internal: f.trace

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
