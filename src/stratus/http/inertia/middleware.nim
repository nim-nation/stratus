## stratus/http/inertia/middleware — the asset-version handshake.
##
## One pure factory, mounted around the subtree that speaks Inertia. It does
## three things: bind the adapter into the request scope, answer 409 when the
## client's asset version is stale, and mark every answered response as
## negotiated on X-Inertia. The binding is what lets handlers call
## x.respondPage(p) without ever receiving the adapter.

import vessel
import ../exchange
import ../middleware
import ../types
import ./request
import ./config
import ./faults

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
      let info = requestInfo(x)
      let stale = info.isInertia and x.methodName() == "GET" and
        version.len > 0 and info.version != version
      if stale:
        var r = inertiaLocation(currentUrl(x))
        addVary(r)
        x.respond(r)
      else:
        if bridge and not x.rendererSet:
          x.renderer = faults
        next(x)
        if x.isAnswered:
          addVary(x.pending)
