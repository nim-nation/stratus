## stratus/http/middleware — composition of handlers.
##
## A Middleware is a pure factory: it receives the next Handler and returns a
## new Handler. The factory must not suspend or touch the world; the Handler it
## returns does both. The `noSideEffect` in the type enforces that at seal()
## time: a factory that calls a passive or impure routine does not compile.

import ./types
import ./exchange

type
  Middleware* = proc (next: Handler): Handler {.closure, noSideEffect.}
    ## Builds a Handler. Pure: this runs at seal(), not per request.
  ResponseFilter* = proc (r: var Response) {.closure.}
    ## Post-processing runs on the answered response. `var` because Response
    ## owns a move-only Reader.

func chain*(last: Handler; mws: seq[Middleware]): Handler =
  ## Compose right-to-left: mws[0] is the outermost (first to run, last to
  ## finish). The loop runs once at seal().
  result = last
  var i = mws.len - 1
  while i >= 0:
    result = mws[i](result)
    dec i

func filter*(h: Handler): Middleware =
  ## Adapt a pre-handler: it runs first and can answer to stop the chain.
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      h(x)
      if not x.isAnswered:
        next(x)

func onResponse*(f: ResponseFilter): Middleware =
  ## Run f after the inner handler answered. Mutates in place: a Response
  ## cannot be copied because bkStream owns a Reader.
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      next(x)
      if x.isAnswered:
        f(x.pending)

func terminal*(h: Handler): Handler =
  ## A matched route always answers: the handler, or a 404 Fault. Keeping the
  ## fallback inside the chain lets response filters see that 404 too.
  result = proc (x: Exchange) {.passive, closure.} =
    h(x)
    if not x.isAnswered:
      x.fail(notFound(x.methodName() & " " & x.req.path))