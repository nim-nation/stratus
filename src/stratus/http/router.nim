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
    rendererSet*: bool

  RouteInfo* = object
    meth*: string
    path*: string

  Manifest* = object
    routes*: seq[RouteInfo]

  RouterErrorKind* = enum
    reDuplicateRoute
    reDuplicateParam
    reParamInPrefix
    reCycle

  RouterError* = object
    ## A route table that cannot be sealed. Method and path in the message.
    path*: string            # pattern, prefix or cycle chain
    case kind*: RouterErrorKind
    of reDuplicateRoute:
      meth*: string
      other*: string         # the route it collides with, when different
    of reDuplicateParam, reParamInPrefix:
      param*: string
    of reCycle:
      discard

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

  TrieNode = object
    ## One path segment in the sealed dispatch trie. Children are sorted by
    ## segment so a request does a binary search, never a linear route scan.
    children: seq[(string, int)]
    param: int               # -1 when no :param child
    routes: seq[int]         # indices into Sealed.routes, insertion order

  Router* = ref object
    ## A group is a Router with a relative prefix. The prefix is composed
    ## with its mount prefix in seal(), never per request.
    prefix*: string
    entries*: seq[Route]
    middleware*: seq[Middleware]
    mounts*: seq[(string, Router)]
    renderer*: FaultRenderer
    rendererSet*: bool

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
    fallbacks*: seq[(string, FaultRenderer, bool, Handler)]
    ## Segment trie over `routes`: static children sorted, one :param child.
    trie: seq[TrieNode]

# ------------------------------------------------------------- helpers --

proc splitPath(p: string): seq[string] =
  result = @[]
  let parts = p.split('/')
  var i = 0
  while i < parts.len:
    if parts[i].len > 0:
      result.add parts[i]
    inc i

proc normalizePrefix(p: string): string =
  ## A group/mount prefix: leading slash, no trailing slash, no repeated
  ## slashes. "" and "/" both mean the root. Prefixes are static.
  var a = 0
  var b = p.len
  while a < b and p[a] == '/': inc a
  while b > a and p[b - 1] == '/': dec b
  if a == b:
    return ""
  result = "/"
  var i = a
  var prevSlash = true
  while i < b:
    if p[i] == '/':
      if not prevSlash:
        result.add '/'
        prevSlash = true
    else:
      result.add p[i]
      prevSlash = false
    inc i

proc joinPrefix(a, b: string): string =
  ## Compose two normalized prefixes. Two empty prefixes stay empty. Unlike
  ## joinPath, this never invents a "/" for the root.
  if b.len == 0:
    return a
  if a.len == 0:
    return b
  result = a
  if result[result.len - 1] != '/':
    result.add "/"
  var i = 0
  while i < b.len and b[i] == '/': inc i
  while i < b.len:
    result.add b[i]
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

proc prefixParam(prefix: string): string =
  ## The first :param found in a prefix, or "". Prefixes are static because
  ## the 404 fallback matches them as a string, not through the trie.
  let segs = splitPath(prefix)
  var i = 0
  while i < segs.len:
    if isParam(segs[i]):
      return paramName(segs[i])
    inc i
  result = ""

proc sameShape(a, b: seq[string]): bool =
  ## :id and :userId occupy the same slot in the trie, so they are the same
  ## route shape and the second one would be unreachable.
  if a.len != b.len:
    return false
  var i = 0
  while i < a.len:
    let ap = isParam(a[i])
    let bp = isParam(b[i])
    if ap != bp:
      return false
    if not ap and a[i] != b[i]:
      return false
    inc i
  result = true

proc tagOf(meth: string): TagId =
  case meth
  of "GET": result = tag(mGet)
  of "HEAD": result = tag(mHead)
  of "POST": result = tag(mPost)
  of "PUT": result = tag(mPut)
  of "DELETE": result = tag(mDelete)
  of "PATCH": result = tag(mPatch)
  else: result = TagId(0'u32)

proc isHeadRequest(mt: TagId; meth: string): bool =
  ## The runtime carries the tag; a test carries the string. Either one.
  if mt.uint32 != 0'u32:
    result = mt == tag(mHead)
  else:
    result = toUpperAscii(meth) == "HEAD"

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
    if e.other.len > 0 and e.other != e.path:
      result.add " (conflicts with " & e.other & ")"
  of reDuplicateParam:
    result = "duplicate path parameter ':" & e.param & "' in " & e.path
  of reParamInPrefix:
    result = "path parameter ':" & e.param & "' in prefix " & e.path &
             "; prefixes are static, put the parameter in the route pattern"
  of reCycle:
    result = "mount cycle: " & e.path

proc `$`*(e: SealError): string =
  case e.kind
  of seDependency:
    result = $e.dependency
  of seRouter:
    result = $e.router

# -------------------------------------------------------------- router --

proc newRouter(prefix: string): Router =
  Router(prefix: prefix, entries: @[], middleware: @[], mounts: @[],
         renderer: problemJson(), rendererSet: false)

proc routes*(): Router =
  ## The root builder. A mounted group is a Router with a prefix.
  newRouter("")

proc group*(prefix: string): Router =
  ## A router that carries its own relative prefix. It is not attached until
  ## mount(): mount(g) uses g.prefix; mount("/outer", g) composes one more
  ## segment. The prefix is static (no :params) and is normalized here.
  newRouter(normalizePrefix(prefix))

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
  ## rendererSet marks the choice, so a fault bridge mounted by a middleware
  ## (Inertia, content negotiation) only replaces the default.
  r.renderer = f
  r.rendererSet = true
  result = r

proc mount*(r: Router; sub: Router): Router =
  ## Attach a group under its own prefix. Prefixes compose: a group
  ## "/v1" mounted here under "/api" answers at /api/v1/...
  r.mounts.add ("", sub)
  result = r

proc mount*(r: Router; prefix: string; sub: Router): Router =
  ## Attach a sub-router under an explicit prefix. This composes with
  ## sub.prefix; it does not replace it.
  r.mounts.add (normalizePrefix(prefix), sub)
  result = r

proc addRoute(r: Router; meth: string; mt: TagId; path: string; h: Handler;
              mws: seq[Middleware]): Router =
  r.entries.add Route(meth: meth, methodTag: mt, pattern: path,
                      segments: splitPath(path), handler: h,
                      middleware: mws, entry: h, renderer: problemJson(),
                      rendererSet: false)
  result = r

proc get*(r: Router; path: string; h: Handler): Router =
  ## Register a GET route with no route-level middleware.
  r.addRoute("GET", tag(mGet), path, h, @[])

proc post*(r: Router; path: string; h: Handler): Router =
  ## Register a POST route. A successful form/mutation normally answers 303.
  r.addRoute("POST", tag(mPost), path, h, @[])

proc put*(r: Router; path: string; h: Handler): Router =
  ## Register a PUT route.
  r.addRoute("PUT", tag(mPut), path, h, @[])

proc delete*(r: Router; path: string; h: Handler): Router =
  ## Register a DELETE route.
  r.addRoute("DELETE", tag(mDelete), path, h, @[])

proc patch*(r: Router; path: string; h: Handler): Router =
  ## Register a PATCH route.
  r.addRoute("PATCH", tag(mPatch), path, h, @[])

# ---------------------------------------------------------- route defs --

proc route*(r: Router; meth: string; mt: TagId; path: string): RouteDef =
  ## Start a route with an explicit method tag (the fast path used by the
  ## get/post/... helpers). Most callers use route(meth, path) or get().
  RouteDef(router: r, meth: meth, methodTag: mt, path: path, middleware: @[])

proc route*(r: Router; meth: string; path: string): RouteDef =
  ## Start a route with a string method. tagOf() recognizes GET/POST/PUT/
  ## DELETE/PATCH; other verbs compare by string at dispatch.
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
  ## Finish the route and return to the Router, so chaining continues.
  d.router.addRoute(d.meth, d.methodTag, d.path, h, d.middleware)

# ------------------------------------------------------------------ app --

proc stratus*(g: Graph): App =
  App(graph: g, router: routes(), tags: newHttpTags())

proc stratus*(): App =
  ## Happy path: an app with no services gets a fresh empty Graph. Pass an
  ## explicit Graph to stratus(g) when the app needs vessel DI (dep()).
  stratus(newGraph())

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

proc mount*(a: App; sub: Router): App =
  discard a.router.mount(sub)
  result = a

proc mount*(a: App; prefix: string; sub: Router): App =
  discard a.router.mount(prefix, sub)
  result = a

# ---------------------------------------------------------------- seal --

proc miss(x: Exchange) {.passive.} =
  ## Terminal of a fallback chain: the same 404 the router sends, but
  ## inside the middleware so around/onResponse see it.
  x.fail(notFound(x.methodName() & " " & x.req.path))

proc cycleChain(stack: seq[(Router, string)]; start: int;
                base: string): string =
  ## Human-readable mount chain for a cycle error, e.g. "/a -> /b -> /a".
  result = ""
  var i = start
  while i < stack.len:
    let p = if stack[i][1].len == 0: "/" else: stack[i][1]
    if result.len > 0:
      result.add " -> "
    result.add p
    inc i
  result.add " -> "
  if base.len == 0:
    result.add "/"
  else:
    result.add base

proc flatten(r: Router; outer: string; inherited: seq[Middleware];
             inheritedRend: FaultRenderer; inheritedSet: bool;
             stack: seq[(Router, string)];
             acc: var seq[Route];
             fallbacks: var seq[(string, FaultRenderer, bool, Handler)];
             err: var RouterError; failed: var bool) =
  if failed:
    return

  let badPrefix = prefixParam(r.prefix)
  if badPrefix.len > 0:
    err = RouterError(kind: reParamInPrefix, path: r.prefix, param: badPrefix)
    failed = true
    return

  let base = joinPrefix(outer, r.prefix)
  var si = 0
  while si < stack.len:
    if stack[si][0] == r:
      err = RouterError(kind: reCycle, path: cycleChain(stack, si, base))
      failed = true
      return
    inc si
  var stackNext = stack
  stackNext.add (r, base)

  let rend = if r.rendererSet: r.renderer else: inheritedRend
  let rendSet = r.rendererSet or inheritedSet

  var mw = inherited
  var i = 0
  while i < r.middleware.len:
    mw.add r.middleware[i]
    inc i

  # Every prefix gets a fallback, root included: an unmatched path still
  # runs the middleware and renderer of the subtree that owns it. The prefix
  # is normalized once here; an unmatched 404 only compares. The explicit
  # flag travels with the renderer so a bridge cannot override a mounted
  # format, and a group inherits its parent's renderer unless it set one.
  fallbacks.add (base, rend, rendSet, chain(miss, mw))

  i = 0
  while i < r.entries.len:
    let rt = r.entries[i]
    let pat = joinPath(base, rt.pattern)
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
      renderer: rend,
      rendererSet: rendSet)
    inc i

  i = 0
  while i < r.mounts.len:
    let m = r.mounts[i][0]
    let badMount = prefixParam(m)
    if badMount.len > 0:
      err = RouterError(kind: reParamInPrefix, path: m, param: badMount)
      failed = true
      return
    flatten(r.mounts[i][1], joinPrefix(base, m), mw, rend, rendSet,
            stackNext, acc, fallbacks, err, failed)
    if failed:
      return
    inc i

proc validateRoutes(flat: seq[Route]): Result[int, RouterError] =
  ## Duplicate (method, shape) pairs and repeated :param names are startup
  ## errors: the first route would silently win otherwise. The trie has one
  ## :param child per node, so /u/:id and /u/:userId are the same shape.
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
         sameShape(flat[i].segments, flat[j].segments):
        return err[int, RouterError](
          RouterError(kind: reDuplicateRoute, meth: flat[i].meth,
                      path: flat[i].pattern, other: flat[j].pattern))
      inc j
    inc i
  result = ok[int, RouterError](flat.len)

proc newNode(): TrieNode =
  TrieNode(children: @[], param: -1, routes: @[])

proc insertTrie(trie: var seq[TrieNode]; segments: seq[string]; ri: int) =
  ## Insert one route in O(segments * children). seal-time only.
  var ni = 0
  var si = 0
  while si < segments.len:
    let seg = segments[si]
    if isParam(seg):
      if trie[ni].param < 0:
        trie.add newNode()
        trie[ni].param = trie.len - 1
      ni = trie[ni].param
    else:
      var lo = 0
      var hi = trie[ni].children.len
      while lo < hi:
        let mid = (lo + hi) div 2
        if trie[ni].children[mid][0] < seg:
          lo = mid + 1
        else:
          hi = mid
      if lo < trie[ni].children.len and trie[ni].children[lo][0] == seg:
        ni = trie[ni].children[lo][1]
      else:
        trie.add newNode()
        let fresh = trie.len - 1
        var kids: seq[(string, int)] = @[]
        var k = 0
        while k < lo:
          kids.add trie[ni].children[k]
          inc k
        kids.add (seg, fresh)
        while k < trie[ni].children.len:
          kids.add trie[ni].children[k]
          inc k
        trie[ni].children = kids
        ni = fresh
    inc si
  trie[ni].routes.add ri

proc seal*(a: App): Result[Sealed, SealError] =
  case a.graph.seal()
  of Err(e):
    return err[Sealed, SealError](
      SealError(kind: seDependency, dependency: e))
  of Ok(g):
    var flat: seq[Route] = @[]
    var fallbacks: seq[(string, FaultRenderer, bool, Handler)] = @[]
    var stack: seq[(Router, string)] = @[]
    var routeErr = RouterError(kind: reCycle, path: "")
    var failed = false
    flatten(a.router, "", @[], a.router.renderer, a.router.rendererSet,
            stack, flat, fallbacks, routeErr, failed)
    if failed:
      return err[Sealed, SealError](SealError(kind: seRouter, router: routeErr))
    case validateRoutes(flat)
    of Err(e):
      return err[Sealed, SealError](SealError(kind: seRouter, router: e))
    of Ok(n):
      discard
    var trie: seq[TrieNode] = @[]
    trie.add newNode()
    var ti = 0
    while ti < flat.len:
      insertTrie(trie, flat[ti].segments, ti)
      inc ti
    var man = Manifest(routes: @[])
    var i = 0
    while i < flat.len:
      man.routes.add RouteInfo(meth: flat[i].meth, path: flat[i].pattern)
      inc i
    result = ok[Sealed, SealError](
      Sealed(graph: g, tags: a.tags, routes: flat, manifest: man,
             fallbacks: fallbacks, trie: trie))

proc manifest*(s: Sealed): Manifest =
  ## The sealed route table, flattened: method + path. Read-only; tooling
  ## and docs consume it, dispatch does not.
  result = s.manifest

proc routeCount*(s: Sealed): int =
  ## Number of flattened routes. Useful in startup logs and tests.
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

proc cmpSeg(path: string; a, b: int; seg: string): int =
  ## Lexicographic compare of path[a..<b] against seg, without allocating.
  let n = b - a
  var m = n
  if seg.len < m:
    m = seg.len
  var i = 0
  while i < m:
    if path[a + i] < seg[i]:
      return -1
    if path[a + i] > seg[i]:
      return 1
    inc i
  if n < seg.len:
    return -1
  if n > seg.len:
    return 1
  result = 0

proc findChild(s: Sealed; ni: int; path: string; a, b: int): int =
  ## Binary search over the sorted static children of a trie node.
  var lo = 0
  var hi = s.trie[ni].children.len - 1
  while lo <= hi:
    let mid = (lo + hi) div 2
    let c = cmpSeg(path, a, b, s.trie[ni].children[mid][0])
    if c == 0:
      return mid
    if c < 0:
      hi = mid - 1
    else:
      lo = mid + 1
  result = -1

proc matchTrie(s: Sealed; ni: int; path: string; pos: int;
               mt: TagId; meth: string): int =
  ## DFS with backtracking: static children first, then :param. Depth fixes
  ## the path offset, so every trie node is visited at most once per request.
  ## The method is a parameter, not the exchange's: a HEAD can be re-matched
  ## as GET without touching the request the handler sees.
  var p = pos
  while p < path.len and path[p] == '/':
    inc p
  if p == path.len:
    var i = 0
    while i < s.trie[ni].routes.len:
      let ri = s.trie[ni].routes[i]
      let rt = s.routes[ri]
      if sameMethod(rt.methodTag, mt, rt.meth, meth):
        return ri
      inc i
    return -1
  let start = p
  while p < path.len and path[p] != '/':
    inc p
  let ci = findChild(s, ni, path, start, p)
  if ci >= 0:
    let hit = matchTrie(s, s.trie[ni].children[ci][1], path, p, mt, meth)
    if hit >= 0:
      return hit
  if s.trie[ni].param >= 0:
    return matchTrie(s, s.trie[ni].param, path, p, mt, meth)
  result = -1

proc fallbackIndex(s: Sealed; path: string): int =
  ## Longest matching prefix. The root "" always matches, so there is no
  ## "no fallback" case.
  result = 0
  var best = -1
  var i = 0
  while i < s.fallbacks.len:
    let p = s.fallbacks[i][0]
    var match = p.len == 0 or path == p
    if not match and path.len > p.len and path.startsWith(p):
      match = path[p.len] == '/'
    if match and p.len > best:
      best = p.len
      result = i
    inc i

proc dispatch*(s: Sealed; x: Exchange) {.passive.} =
  ## Match and run the route (or the owning subtree's 404 chain). The
  ## renderer travels with the route/prefix; a middleware bridge installed
  ## earlier only replaces the default (rendererSet guards it).
  ## HEAD answers the headers a GET would have sent. The runtime already
  ## suppresses the body and fills Content-Length from it; the router only
  ## has to reach the same route. An explicit HEAD route wins (first pass);
  ## only when nothing matched is the request re-matched as GET.
  var idx = s.matchTrie(0, x.req.path, 0, x.req.methodTag, x.req.meth)
  if idx < 0 and isHeadRequest(x.req.methodTag, x.req.meth):
    idx = s.matchTrie(0, x.req.path, 0, tag(mGet), "GET")
  if idx < 0:
    # Route the 404 through the owning subtree's chain: around/onResponse,
    # CORS, logging and security headers must see it too.
    let fi = s.fallbackIndex(x.req.path)
    x.renderer = s.fallbacks[fi][1]
    x.rendererSet = s.fallbacks[fi][2]
    x.params = @[]
    s.fallbacks[fi][3](x)
    return

  x.matched = true
  let rt = s.routes[idx]
  # The trie already matched the shape; this pass only extracts :param values.
  var params: seq[(string, string)] = @[]
  discard matchPath(rt.segments, x.req.path, params)
  x.params = params
  x.renderer = rt.renderer
  x.rendererSet = rt.rendererSet
  rt.entry(x)
  if not x.isAnswered:
    x.fail(notFound(x.methodName() & " " & x.req.path))

proc answer*(s: Sealed; x: Exchange) {.passive.} =
  ## Dispatch, turning an unhandled error into a 500. serveConn keeps only
  ## connection-level errors; a handler bug must still answer.
  ##
  ## Two arms on purpose: an ErrorCode carries its name, and a catchable ref
  ## exception is still turned into a 500. Panics (bounds checks, asserts)
  ## are fatal in Nimony 0.6.5 before this point and cannot be caught here.
  ## The page hides the detail for 500s; the string is for the log and for a
  ## renderer that explicitly chooses to expose it, never a stack trace. The
  ## default problemJson and faultText renderers drop it for Internal.
  var code = ""
  try:
    s.dispatch(x)
  except ErrorCode as e:
    code = $e
  except:
    code = "handler defect"
  if code.len > 0:
    x.fail(internal(code))
