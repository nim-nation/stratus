## stratus/http/view — one value for a rendered page.
##
## A `Response` is what the socket gets; a `View` is what a page is. Both
## folio (a `Doc` and nothing else) and Inertia (a shell or a page object)
## produce a View and the handler ends in the same terminal: `x.respond(view)`.
##
## The one difference between a static and a dynamic page lives in the
## producer, not in a second verb: `document(html)` is the only
## representation, `representation(body)` is the machine one. The producer
## has already decided which one this request wants.
##
## `intoResponse` is the only place that fixes Content-Type, `Vary` and
## `X-Content-Type-Options` for a page, so a folio site and an Inertia app
## cannot disagree about the headers a page carries.

import std/[strutils]
import ./types
import ./exchange

type
  View* = object
    ## A page ready to answer: bytes, the media type and the headers it
    ## carries. No cache policy: a View has no ETag story without a request,
    ## and promising one here would be a lie.
    status*: int
    body*: string
    contentType*: string
    headers*: Headers
    vary*: seq[string]

func document*(html: string; status = 200): View =
  ## The HTML representation: a full document, already escaped by whoever
  ## built it (folio's `Doc`, the Inertia shell).
  result = View(status: status, body: html,
                contentType: "text/html; charset=utf-8",
                headers: newSeq[Header](), vary: @[])

func representation*(body: string; status = 200;
                     contentType = "application/json; charset=utf-8"): View =
  ## The machine representation of the same page (the Inertia page object).
  result = View(status: status, body: body, contentType: contentType,
                headers: newSeq[Header](), vary: @[])

proc withHeader*(v: sink View; name, value: string): View =
  ## APPEND a header. The canonical Content-Type/Vary/nosniff are set by
  ## `intoResponse` after these, so a custom one cannot shadow them by
  ## accident.
  result = v
  result.headers.add(name, value)

proc withVary*(v: sink View; token: string): View =
  ## The request header this resource is negotiated on, e.g. "X-Inertia".
  result = v
  result.vary.add token

func withStatus*(v: View; status: int): View =
  result = v
  result.status = status

func hasVary(tokens: seq[string]; token: string): bool =
  let wanted = toLowerAscii(token)
  for t in tokens:
    if toLowerAscii(t) == wanted:
      return true
  result = false

func varyHeader*(tokens: seq[string]): string =
  ## Join the tokens once, case-insensitively deduplicated, in order.
  result = ""
  for t in tokens:
    if hasVary(result.split(", "), t):
      continue
    if result.len > 0:
      result.add ", "
    result.add t

proc intoResponse*(v: View): Response =
  ## The one conversion: bytes plus the headers every page owns.
  result = Response(status: v.status, headers: newSeq[Header](),
                    body: bkBytes, data: v.body)
  var i = 0
  while i < v.headers.len:
    result.headers.add(v.headers[i].name, v.headers[i].value)
    inc i
  result.setHeader("Content-Type", v.contentType)
  result.setHeader("X-Content-Type-Options", "nosniff")
  let vary = varyHeader(v.vary)
  if vary.len > 0:
    result.setHeader("Vary", vary)

func viewFaults*(page: proc (x: Exchange; f: Fault): View {.closure.}): FaultRenderer =
  ## The single fault-page seam: a folio 404 and an Inertia error page are
  ## the same shape. Mount it with `.render(...)`; the Inertia bridge only
  ## replaces a default renderer, never a mounted one.
  result = renderer(proc (x: Exchange; f: Fault): Response {.closure.} =
    result = page(x, f).intoResponse())