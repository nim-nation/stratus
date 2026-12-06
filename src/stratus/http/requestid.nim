## requestid — a v7 UUID per request, for logs and tracing.
##
## The middleware preserves an incoming canonical UUID (when trusted) or
## generates a fresh v7. The value is bound in the request scope and echoed
## in the response header, so a handler and the access log see the same id.
##
## The generator is a thread-local `V7Generator`: the middleware runs on the
## pool lane that owns the connection, so no lock and no global are needed.

import std/result
import vessel
import glyph
import ./[types, exchange, middleware]

type
  RequestIdConfig* = object
    header*: string
      ## Request and response header. Default `X-Request-ID`.
    trustIncoming*: bool
      ## Reuse a client-supplied UUID when it parses canonically. The value
      ## is normalised; malformed input is replaced, never echoed.

let kRequestId = localKey[string]("stratus.request.id")
var v7Gen {.threadvar.}: V7Generator

func defaultRequestIdConfig*(): RequestIdConfig =
  ## The recommended configuration: one conventional header, valid client
  ## ids preserved.
  RequestIdConfig(header: "X-Request-ID", trustIncoming: true)

func requestIdMiddleware*(cfg: RequestIdConfig): Middleware =
  ## A pure factory. The returned handler reads the incoming header, binds
  ## the id and echoes it on the answered response (including 404s).
  let header = if cfg.header.len > 0: cfg.header else: "X-Request-ID"
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      var id = ""
      if cfg.trustIncoming:
        case parseUuid(x.header(header))
        of Ok(u):
          id = $u
        of Err(_):
          discard
      if id.len == 0:
        case newV7(v7Gen)
        of Ok(u):
          id = $u
        of Err(_):
          # The CSPRNG failed. The request still runs; it simply carries no
          # id. Do not invent one from a predictable source.
          discard
      if id.len > 0:
        x.scope.bindLocal(kRequestId, id)
        # Stage the header before the handler runs: if it raises, `answer`
        # renders a 500 through `fail`, and `respond` merges pending headers.
        x.pending.setHeader(header, id)
      next(x)
      if x.isAnswered and id.len > 0:
        x.pending.setHeader(header, id)

func requestIdMiddleware*(): Middleware =
  ## The default middleware. Equivalent to
  ## `requestIdMiddleware(defaultRequestIdConfig())`.
  requestIdMiddleware(defaultRequestIdConfig())

proc requestId*(x: Exchange): string =
  ## The id bound by `requestIdMiddleware`, or `""` when it is not mounted.
  case x.scope.local(kRequestId)
  of Ok(id):
    result = id
  of Err(_):
    result = ""
