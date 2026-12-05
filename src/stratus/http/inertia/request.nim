## stratus/http/inertia/request — read the Inertia headers.
##
## Pure reads over the request: whether this is an Inertia visit, which
## component the client is on, and which props a partial reload asked for.
## No policy here; page.nim decides inclusion.

import std/[strutils]
import ../exchange
import ../types

type
  RequestInfo* = object
    ## What the client asked for, decoded once per response. Treat it as
    ## read-only: page.nim owns the inclusion policy.
    isInertia*: bool
    version*: string
    component*: string
    only*: seq[string]        ## X-Inertia-Partial-Data
    exceptData*: seq[string]  ## X-Inertia-Partial-Except
    reset*: seq[string]       ## decoded, not applied yet
    exceptOnce*: seq[string]  ## X-Inertia-Except-Once-Props

proc splitList*(s: string): seq[string] =
  ## Comma-separated header value, trimmed, empty entries dropped. Exported
  ## for tests and for adapters that read another comma-separated header.
  result = @[]
  if s.len == 0:
    return
  let parts = s.split(',')
  var i = 0
  while i < parts.len:
    let item = parts[i].strip()
    if item.len > 0:
      result.add item
    inc i

proc isInertia*(x: Exchange): bool =
  ## An Inertia visit, not a browser navigation.
  result = toLowerAscii(x.header("X-Inertia")) == "true"

proc requestInfo*(x: Exchange): RequestInfo =
  ## Decode every Inertia header once. The adapter never reads them again.
  result = RequestInfo(
    isInertia: isInertia(x),
    version: x.header("X-Inertia-Version"),
    component: x.header("X-Inertia-Partial-Component"),
    only: splitList(x.header("X-Inertia-Partial-Data")),
    exceptData: splitList(x.header("X-Inertia-Partial-Except")),
    reset: splitList(x.header("X-Inertia-Reset")),
    exceptOnce: splitList(x.header("X-Inertia-Except-Once-Props")))

proc currentUrl*(x: Exchange; override = ""): string =
  ## The page URL Inertia records in history: path plus the query string.
  ## An explicit withUrl() wins over the request.
  if override.len > 0:
    result = override
  elif x.req.query.len > 0:
    result = x.req.path & "?" & x.req.query
  else:
    result = x.req.path

proc addVary*(r: var Response) =
  ## Mark the response as negotiated on X-Inertia, keeping existing tokens.
  let current = r.headers.get("Vary")
  if current.len == 0:
    r.headers.setHeader("Vary", "X-Inertia")
  elif not toLowerAscii(current).contains("x-inertia"):
    r.headers.setHeader("Vary", current & ", X-Inertia")

proc inertiaLocation*(url: string; status = 409): Response =
  ## Ask the client for a full visit (409 + X-Inertia-Location). This is the
  ## asset-version handshake and the external-redirect path.
  result = empty(status)
  result.headers.setHeader("X-Inertia-Location", url)