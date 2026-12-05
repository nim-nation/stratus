## stratus/http/router — routes, mounts and the manifest.
##
## A Router is a value builder. seal() flattens it into a Sealed: one route
## list with its middleware already composed into a single Handler, a renderer
## per subtree, and a manifest that docs and tooling can consume.

import std/[result, strutils]
import std/http/httpmsg
import vessel
import ./types
import ./exchange
import ./middleware

type
  Route* = ref object
    meth*: string
    methodTag*: TagId
    pattern*: string
    segments*: seq[string]
    handler*: Handler
    middleware*: seq[Middleware]
    entry*: Handler
    renderer*: FaultRenderer

  RouteInfo* = object
    meth*: string
    path*: string

  Manifest* = object
    routes*: seq[RouteInfo]

  RouterErrorKind* = enum
    reDuplicateRoute
    reDuplicateParam

  RouterError* = object
    ## A route table that cannot be sealed. Method and path in the message.
    path*: string            # the pattern involved, in both cases
    case kind*: RouterErrorKind
    of reDuplicateRoute:
      meth*: string
    of reDuplicateParam:
      param*: string

  SealErrorKind* = enum
    seDependency
    seRouter

  SealError* = object
    ## seal() can fail while building the graph or while validating routes.
    case kind*: SealErrorKind
    of seDependency:
      dependency*: DepError
    of seRouter:
      router*: RouterError

  Router* = ref object
    entries*: seq[Route]
    middleware*: seq[Middleware]
    mounts*: seq[(string, Router)]
    renderer*: FaultRenderer

  App* = ref object
    graph*: Graph
    router*: Router
    tags*: HttpTags

  RouteDef* = ref object
    ## A route under construction: let a single route carry its own
    ## middleware without mounting a sub-router at "/".
    router*: Router
    meth*: string
    methodTag*: TagId
    path*: string
    middleware*: seq[Middleware]

  Sealed* = ref object
    graph*: Graph
    tags*: HttpTags
    routes*: seq[Route]
    manifest*: Manifest
    ## One fallback chain per mounted prefix (root "" included): an
    ## unmatched 404 still runs the middleware and the renderer of the
    ## subtree that owns the path.
    fallbacks*: seq[(string, FaultRenderer, Handler)]

# ------------------------------------------------------------- helpers --

proc splitPath(p: string): seq[string] =
  result = @[]
  let parts = p.split('/')
  var i = 0
  while i < parts.len:
    if parts[i].len > 0:
      result.add parts[i]
    inc i

proc joinPath(a, b: string): string =
  if b.len == 0 or b == "/":
    result = if a.len == 0: "/" else: a
  elif a.len == 0:
    result = b
  else:
    result = a
    if result[result.len - 1] != '/':
      result.add "/"
    var i = 0
    while i < b.len and b[i] == '/': inc i
    while i < b.len:
      result.add b[i]
      inc i

proc paramName(seg: string): string =
  result = ""
  var i = 1
  while i < seg.len:
    result.add seg[i]
    inc i

proc isParam(seg: string): bool =
  result = seg.len > 0 and seg[0] == ':'

proc tagOf(meth: string): TagId =
  case meth
  of "GET": result = tag(mGet)
  of "POST": result = tag(mPost)
  of "PUT": result = tag(mPut)
  of "DELETE": result = tag(mDelete)
  of "PATCH": result = tag(mPatch)
  else: result = TagId(0'u32)

proc sameMethod(a, b: TagId; methA, methB: string): bool =
  # The TagId is the fast path; string fallback for tests and unknown verbs.
  if a.uint32 == 0'u32 or b.uint32 == 0'u32:
    result = methA == methB
  else:
    result = a == b

proc `$`*(e: RouterError): string =
  case e.kind
  of reDuplicateRoute:
    result = "duplicate route: " & e.meth & " " & e.path
  of reDuplicateParam:
    result = "duplicate path parameter ':" & e.param & "' in " & e.path

proc `$`*(e: SealError): string =
  case e.kind
  of seDependency:
    result = $e.dependency
  of seRouter:
    result = $e.router

# -------------------------------------------------------------- router --

proc routes*(): Router =
  Router(entries: @[], middleware: @[], mounts: @[], renderer: problemJson())

proc before*(r: Router; h: Handler): Router =
  ## A pre-handler: it runs before the rest and can answer to stop the chain.
  r.middleware.add filter(h)
  result = r

proc around*(r: Router; m: Middleware): Router =
  ## An around middleware: it wraps everything mounted below this router.
  r.middleware.add m
  result = r

proc onResponse*(r: Router; f: ResponseFilter): Router =
  ## A pure post-processor for every route in this subtree.
  r.middleware.add onResponse(f)
  result = r

proc render*(r: Router; f: FaultRenderer): Router =
  ## A renderer is mounted, not sniffed: this subtree speaks this format.
  r.renderer = f
  result = r

proc mount*(r: Router; prefix: string; sub: Router): Router =
  r.mounts.add (prefix, sub)
  result = r

proc addRoute(r: Router; meth: string; mt: TagId; path: string; h: Handler;
              mws: seq[Middleware]): Router =
  r.entries.add Route(meth: meth, methodTag: mt, pattern: path,
                      segments: splitPath(path), handler: h,
                      middleware: mws, entry: h, renderer: problemJson())
  result = r

proc get*(r: Router; path: string; h: Handler): Router =
  r.addRoute("GET", tag(mGet), path, h, @[])

proc post*(r: Router; path: string; h: Handler): Router =
  r.addRoute("POST", tag(mPost), path, h, @[])

proc put*(r: Router; path: string; h: Handler): Router =
  r.addRoute("PUT", tag(mPut), path, h, @[])

proc delete*(r: Router; path: string; h: Handler): Router =
  r.addRoute("DELETE", tag(mDelete), path, h, @[])

proc patch*(r: Router; path: string; h: Handler): Router =
  r.addRoute("PATCH", tag(mPatch), path, h, @[])

# ---------------------------------------------------------- route defs --

proc route*(r: Router; meth: string; mt: TagId; path: string): RouteDef =
  RouteDef(router: r, meth: meth, methodTag: mt, path: path, middleware: @[])

proc route*(r: Router; meth: string; path: string): RouteDef =
  r.route(meth, tagOf(meth), path)

proc get*(r: Router; path: string): RouteDef =
  r.route("GET", tag(mGet), path)

proc post*(r: Router; path: string): RouteDef =
  r.route("POST", tag(mPost), path)

proc put*(r: Router; path: string): RouteDef =
  r.route("PUT", tag(mPut), path)

proc delete*(r: Router; path: string): RouteDef =
  r.route("DELETE", tag(mDelete), path)

proc patch*(r: Router; path: string): RouteDef =
  r.route("PATCH", tag(mPatch), path)

proc before*(d: RouteDef; h: Handler): RouteDef =
  d.middleware.add filter(h)
  result = d

proc around*(d: RouteDef; m: Middleware): RouteDef =
  d.middleware.add m
  result = d

proc onResponse*(d: RouteDef; f: ResponseFilter): RouteDef =
  d.middleware.add onResponse(f)
  result = d

proc handle*(d: RouteDef; h: Handler): Router =
  d.router.addRoute(d.meth, d.methodTag, d.path, h, d.middleware)

# ------------------------------------------------------------------ app --

proc stratus*(g: Graph): App =
  App(graph: g, router: routes(), tags: newHttpTags())

proc before*(a: App; h: Handler): App =
  discard a.router.before(h)
  result = a

proc around*(a: App; m: Middleware): App =
  discard a.router.around(m)
  result = a

proc onResponse*(a: App; f: ResponseFilter): App =
  discard a.router.onResponse(f)
  result = a

proc render*(a: App; f: FaultRenderer): App =
  discard a.router.render(f)
  result = a

proc mount*(a: App; prefix: string; sub: Router): App =
  discard a.router.mount(prefix, sub)
  result = a

# ---------------------------------------------------------------- seal --

proc miss(x: Exchange) {.passive.} =
  ## Terminal of a fallback chain: the same 404 the router sends, but
  ## inside the middleware so around/onResponse see it.
  x.fail(notFound(x.methodName() & " " & x.req.path))

proc flatten(r: Router; prefix: string; inherited: seq[Middleware];
             acc: var seq[Route];
             fallbacks: var seq[(string, FaultRenderer, Handler)]) =
  var mw = inherited
  var i = 0
  while i < r.middleware.len:
    mw.add r.middleware[i]
    inc i

  let rend = r.renderer
  # Every prefix gets a fallback, root included: an unmatched path still
  # runs the middleware of the subtree that owns it.
  fallbacks.add (prefix, rend, chain(miss, mw))

  i = 0
  while i < r.entries.len:
    let rt = r.entries[i]
    let pat = joinPath(prefix, rt.pattern)
    var routeMw = mw
    var j = 0
    while j < rt.middleware.len:
      routeMw.add rt.middleware[j]
      inc j
    let entry = chain(terminal(rt.handler), routeMw)
    acc.add Route(
      meth: rt.meth,
      methodTag: rt.methodTag,
      pattern: pat,
      segments: splitPath(pat),
      handler: rt.handler,
      middleware: routeMw,
      entry: entry,
      renderer: rend)
    inc i

  i = 0
  while i < r.mounts.len:
    flatten(r.mounts[i][1], joinPath(prefix, r.mounts[i][0]), mw, acc, fallbacks)
    inc i

proc validateRoutes(flat: seq[Route]): Result[int, RouterError] =
  ## Duplicate (method, path) pairs and repeated :param names are startup
  ## errors: the first route would silently win otherwise.
  ## Result[void, E] is not expressible in Nimony, so Ok carries the count.
  var i = 0
  while i < flat.len:
    var names: seq[string] = @[]
    var si = 0
    while si < flat[i].segments.len:
      let seg = flat[i].segments[si]
      if isParam(seg):
        let n = paramName(seg)
        var seen = false
        for prev in names:
          if prev == n:
            seen = true
        if seen:
          return err[int, RouterError](
            RouterError(kind: reDuplicateParam, path: flat[i].pattern, param: n))
        names.add n
      inc si
    var j = 0
    while j < i:
      if sameMethod(flat[i].methodTag, flat[j].methodTag,
                    flat[i].meth, flat[j].meth) and
         flat[i].pattern == flat[j].pattern:
        return err[int, RouterError](
          RouterError(kind: reDuplicateRoute, meth: flat[i].meth,
                      path: flat[i].pattern))
      inc j
    inc i
  result = ok[int, RouterError](flat.len)

proc seal*(a: App): Result[Sealed, SealError] =
  case a.graph.seal()
  of Err(e):
    return err[Sealed, SealError](
      SealError(kind: seDependency, dependency: e))
  of Ok(g):
    var flat: seq[Route] = @[]
    var fallbacks: seq[(string, FaultRenderer, Handler)] = @[]
    flatten(a.router, "", @[], flat, fallbacks)
    case validateRoutes(flat)
    of Err(e):
      return err[Sealed, SealError](SealError(kind: seRouter, router: e))
    of Ok(n):
      discard
    var man = Manifest(routes: @[])
    var i = 0
    while i < flat.len:
      man.routes.add RouteInfo(meth: flat[i].meth, path: flat[i].pattern)
      inc i
    result = ok[Sealed, SealError](
      Sealed(graph: g, tags: a.tags, routes: flat, manifest: man,
             fallbacks: fallbacks))

proc manifest*(s: Sealed): Manifest =
  result = s.manifest

proc routeCount*(s: Sealed): int =
  result = s.routes.len

# -------------------------------------------------------------- dispatch --

proc segmentEq(path: string; a, b: int; seg: string): bool =
  if b - a != seg.len: return false
  var i = 0
  while i < seg.len:
    if path[a + i] != seg[i]:
      return false
    inc i
  result = true

proc slice(s: string; a, b: int): string =
  result = ""
  var i = a
  while i < b:
    result.add s[i]
    inc i

proc matchPath(route: seq[string]; path: string;
               params: var seq[(string, string)]): bool =
  ## Match without building a seq of segments for the request. Static
  ## segments compare in place; only a :param allocates its value.
  var pos = 0
  var ri = 0
  while ri < route.len:
    while pos < path.len and path[pos] == '/':
      inc pos
    let start = pos
    while pos < path.len and path[pos] != '/':
      inc pos
    if start == pos:
      return false
    let rs = route[ri]
    if isParam(rs):
      params.add (paramName(rs), slice(path, start, pos))
    elif not segmentEq(path, start, pos, rs):
      return false
    inc ri
  while pos < path.len and path[pos] == '/':
    inc pos
  result = pos == path.len

proc findRoute(s: Sealed; x: Exchange; params: var seq[(string, string)]): int =
  var i = 0
  while i < s.routes.len:
    let rt = s.routes[i]
    if sameMethod(rt.methodTag, x.req.methodTag, rt.meth, x.req.meth):
      # A failed attempt must not leave partial params for the next route.
      let n = params.len
      if matchPath(rt.segments, x.req.path, params):
        return i
      params.setLen(n)
    inc i
  result = -1

proc trimSlash(p: string): string =
  result = ""
  var n = p.len
  while n > 1 and p[n - 1] == '/':
    dec n
  var i = 0
  while i < n:
    result.add p[i]
    inc i

proc fallbackIndex(s: Sealed; path: string): int =
  ## Longest matching prefix. The root "" always matches, so there is no
  ## "no fallback" case.
  result = 0
  var best = -1
  var i = 0
  while i < s.fallbacks.len:
    let p = trimSlash(s.fallbacks[i][0])
    var match = p.len == 0 or path == p
    if not match and path.len > p.len and path.startsWith(p):
      match = path[p.len] == '/'
    if match and p.len > best:
      best = p.len
      result = i
    inc i

proc dispatch*(s: Sealed; x: Exchange) {.passive.} =
  var params: seq[(string, string)] = @[]
  let idx = s.findRoute(x, params)
  if idx < 0:
    # Route the 404 through the owning subtree's chain: around/onResponse,
    # CORS, logging and security headers must see it too.
    let fi = s.fallbackIndex(x.req.path)
    x.renderer = s.fallbacks[fi][1]
    x.params = @[]
    s.fallbacks[fi][2](x)
    return

  let rt = s.routes[idx]
  x.params = params
  x.renderer = rt.renderer
  rt.entry(x)
  if not x.isAnswered:
    x.fail(notFound(x.methodName() & " " & x.req.path))

proc answer*(s: Sealed; x: Exchange) {.passive.} =
  ## Dispatch, turning an unhandled error into a 500. serveConn keeps only
  ## connection-level errors; a handler bug must still answer.
  try:
    s.dispatch(x)
  except ErrorCode as e:
    x.fail(internal($e))
