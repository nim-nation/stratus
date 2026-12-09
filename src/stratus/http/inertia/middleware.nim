## stratus/http/inertia/middleware — the asset-version handshake and the
## response protocol.
##
## One pure factory, mounted around the subtree that speaks Inertia. It binds
## the adapter into the request scope, answers 409 when the client's asset
## version is stale, normalizes redirects for an Inertia visit, and marks every
## answered response as negotiated on X-Inertia. The binding is what lets
## handlers call x.respond(p) without ever receiving the adapter.

import std/[strutils, uri]
import vessel
import ../assets
import ../exchange
import ../middleware
import ../types
import ./request
import ./config
import ./faults

proc refererPath(referer: string): string =
  ## The path and query of a Referer, for the empty-response redirect.
  if referer.len == 0:
    return "/"
  let u = parseUri(referer)
  if u.path.len == 0:
    return "/"
  result = u.path
  if u.query.len > 0:
    result.add "?" & u.query

proc isExternal(loc: string): bool =
  ## Phoenix treats anything that does not start with "/" as external. A
  ## fragment-only location stays a fragment redirect, not an external one.
  result = not loc.startsWith("/") and not loc.startsWith("#") and
    not loc.startsWith("?")

func inertiaMiddleware*(ia: Inertia): Middleware =
  ## Bind the adapter for this request, answer the version handshake, add
  ## Vary: X-Inertia and install the error-page bridge. The binding happens
  ## before next(), so every handler in the subtree (and the 409 path itself)
  ## sees the same value.
  ##
  ## The bridge is built once here, at seal time, and holds only the adapter.
  ## It does not capture the exchange, so no reference cycle is created per
  ## request. It replaces the default renderer only: a route or subtree that
  ## mounted its own renderer (an API) keeps it.
  let version = ia.version
  let bridge = ia.errorComponent.len > 0
  var faults = problemJson()
  if bridge:
    faults = inertiaFaults(ia)
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      x.scope.bindLocal(kInertia, ia)
      # The adapter owns its build: the files the shell loads are answered
      # here with the shared static terminal (content type, cache, ETag).
      # Unknown paths under the prefix are a plain problem+json 404, never
      # the Inertia error page: a missing chunk must look like a missing file.
      if ia.ui.count > 0 and tryAssets(x, ia.ui):
        return
      let info = requestInfo(x)
      let stale = info.isInertia and x.methodName() == "GET" and
        version.len > 0 and info.version != version
      if stale:
        var r = inertiaLocation(currentUrl(x))
        r.setHeader("X-Inertia-Version", version)
        addVary(r)
        x.respond(r)
        return

      if bridge and not x.rendererSet:
        x.renderer = faults
      next(x)

      if not x.isAnswered:
        return

      if info.isInertia:
        ## 303 after a non-GET is the protocol contract. A handler that
        ## returned 301/302 still gets the browser to follow with GET.
        let httpMethod = toUpperAscii(x.methodName())
        if x.pending.status in [301, 302] and
            (httpMethod == "PUT" or httpMethod == "PATCH" or
             httpMethod == "DELETE" or httpMethod == "QUERY"):
          x.pending.status = 303

        ## An empty 200 on an Inertia visit means "go back", not "blank
        ## page". The referer is the closest thing to where the user was.
        if x.pending.status == 200:
          var emptyBody = false
          case x.pending.body
          of bkEmpty:
            emptyBody = true
          of bkBytes:
            emptyBody = x.pending.data.len == 0
          of bkStream, bkUpgrade:
            discard
          if emptyBody:
            x.pending = redirect(refererPath(x.header("Referer")))

        let loc = x.pending.headers.get("Location")
        if loc.len > 0 and x.pending.status in 300..308:
          if isExternal(loc):
            ## The client follows a location response with a full document
            ## visit, so this is the external-redirect path.
            x.pending.status = 409
            x.pending.removeHeader("Location")
            x.pending.setHeader("X-Inertia-Location", loc)
          elif loc.contains('#') and not info.prefetch:
            ## A fragment cannot survive an Inertia visit; ask the client
            ## for a normal visit so the browser keeps it.
            x.pending.status = 409
            x.pending.removeHeader("Location")
            x.pending.setHeader("X-Inertia-Redirect", loc)

      addVary(x.pending)
