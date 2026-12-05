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

func inertiaMiddleware*(ia: Inertia): Middleware =
  ## Bind the adapter for this request, answer the version handshake and add
  ## Vary: X-Inertia. The binding happens before next(), so every handler in
  ## the subtree (and the 409 path itself) sees the same value.
  let version = ia.version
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
        next(x)
        if x.isAnswered:
          addVary(x.pending)