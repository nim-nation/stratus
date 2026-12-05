## stratus/http/inertia — the server half of the Inertia v3 protocol.
##
## import stratus/http gives you this module:
##
##   let app = stratus(newGraph())
##     .around(inertiaMiddleware(inertia(version = "1", title = "Nimony")))
##     .mount("/", routes().get("/", index))
##
##   proc index(x: Exchange) {.passive.} =
##     let p = page("Users/Index")
##       .put("users", users)
##       .deferred("stats", proc (b: JsonBuilder) = b.put(stats))
##     x.respondPage(p)
##
## The middleware binds the adapter into the request scope; the handler never
## receives it. respondPage(x, ia, p) remains the pure form for tests.
##
## The protocol lives here: the initial page script, X-Inertia, the version
## handshake, 303 redirects, partial reloads and the v3 metadata (deferred,
## merge, prepend, deep merge, once). Live props are not implemented: they
## need a websocket transport the stack does not have.
##
## JSON construction is jot's. This module does not re-export it: that would
## put jot's json"..." literal next to stratus's json(...) response helper in
## every importer. Apps that build props with %* or write deferred props
## import jot themselves; the types in the signatures come from there.

import ./inertia/request
import ./inertia/props
import ./inertia/config
import ./inertia/faults
import ./inertia/page
import ./inertia/middleware

export request
export props
export config
export faults
export page
export middleware
