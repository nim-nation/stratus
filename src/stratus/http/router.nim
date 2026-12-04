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
    prefixes*: seq[(string, FaultRenderer)]
    defaultRenderer*: FaultRenderer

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

proc flatten(r: Router; prefix: string; inherited: seq[Middleware];
             acc: var seq[Route];
             prefixes: var seq[(string, FaultRenderer)]) =
  var mw = inherited
  var i = 0
  while i < r.middleware.len:
    mw.add r.middleware[i]
    inc i

  let rend = r.renderer
  if prefix.len > 0:
    prefixes.add (prefix, rend)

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
    flatten(r.mounts[i][1], joinPath(prefix, r.mounts[i][0]), mw, acc, prefixes)
    inc i

proc seal*(a: App): Result[Sealed, DepError] =
  case a.graph.seal()
  of Err(e):
    return err[Sealed, DepError](e)
  of Ok(g):
    var flat: seq[Route] = @[]
    var prefixes: seq[(string, FaultRenderer)] = @[]
    flatten(a.router, "", @[], flat, prefixes)
    var man = Manifest(routes: @[])
    var i = 0
    while i < flat.len:
      man.routes.add RouteInfo(meth: flat[i].meth, path: flat[i].pattern)
      inc i
    result = ok[Sealed, DepError](
      Sealed(graph: g, tags: a.tags, routes: flat, manifest: man,
             prefixes: prefixes, defaultRenderer: problemJson()))

proc manifest*(s: Sealed): Manifest =
  result = s.manifest

proc routeCount*(s: Sealed): int =
  result = s.routes.len

# -------------------------------------------------------------- dispatch --

proc sameMethod(a, b: TagId; methA, methB: string): bool =
  if a.uint32 == 0'u32 or b.uint32 == 0'u32:
    result = methA == methB
  else:
    result = a == b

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
      if matchPath(rt.segments, x.req.path, params):
        return i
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

proc rendererFor(s: Sealed; path: string): FaultRenderer =
  result = s.defaultRenderer
  var best = -1
  var i = 0
  while i < s.prefixes.len:
    let p = trimSlash(s.prefixes[i][0])
    var match = path == p
    if not match and path.len > p.len and path.startsWith(p):
      match = path[p.len] == '/'
    if match and p.len > best:
      best = p.len
      result = s.prefixes[i][1]
    inc i

proc dispatch*(s: Sealed; x: Exchange) {.passive.} =
  var params: seq[(string, string)] = @[]
  let idx = s.findRoute(x, params)
  if idx < 0:
    x.renderer = s.rendererFor(x.req.path)
    x.fail(notFound(x.methodName() & " " & x.req.path))
    return

  let rt = s.routes[idx]
  x.params = params
  x.renderer = rt.renderer
  rt.entry(x)
  if not x.isAnswered:
    x.fail(notFound(x.methodName() & " " & x.req.path))