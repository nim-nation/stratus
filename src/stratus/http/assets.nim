## stratus/http/assets — serve an `Assets` value.
##
## One implementation, two mounts: `staticRouter` registers one GET per file
## and `tryAssets` is the express-style lookup the Inertia adapter uses for
## its own build. Both read the same bytes that were hashed at boot, with the
## same content type, cache policy and ETag.
##
## An undeclared path is never a handler here: the router's subtree fallback
## answers it, and the adapter answers a plain problem+json 404. A missing
## `.js` must not become an HTML error page.

import std/[strutils, result]
import ../assets

export assets
import ./types
import ./exchange
import ./middleware
import ./router

# ------------------------------------------------------------------ caching --

func cacheControl*(c: CachePolicy): string =
  case c
  of cpRevalidate:
    result = "no-cache"
  of cpImmutable:
    result = "public, max-age=31536000, immutable"
  of cpNone:
    result = ""

func etagOf*(a: Asset): string =
  ## A weak validator: `Config.compression` may re-encode the body, so a
  ## strong ETag would label two byte strings with one identity.
  result = "W/\"" & a.digest & "\""

func weakTag(token: string): string =
  var t = token.strip()
  if t.len > 1 and (t[0] == 'W' or t[0] == 'w') and t[1] == '/':
    t = t[2 .. ^1]
    t = t.strip()
  result = t

proc matchesIfNoneMatch*(x: Exchange; etag: string): bool =
  ## `If-None-Match` semantics: weak comparison, a comma list, `*`, and more
  ## than one header line (`headerAll`).
  let values = x.headerAll("If-None-Match")
  if values.len == 0:
    return false
  let wanted = weakTag(etag)
  for v in values:
    for part in v.split(','):
      let t = weakTag(part)
      if t == "*" or t == wanted:
        return true
  result = false

# --------------------------------------------------------------- the answer --

proc assetBody*(a: Asset; status = 200): Response =
  ## The exact bytes, with the headers a static file owns.
  result = Response(status: status, headers: newSeq[Header](),
                    body: bkBytes, data: a.content)
  result.setHeader("Content-Type", contentTypeOf(a.target))
  result.setHeader("X-Content-Type-Options", "nosniff")
  if a.cache != cpNone:
    result.setHeader("Cache-Control", cacheControl(a.cache))
    result.setHeader("ETag", etagOf(a))

proc notModified*(a: Asset): Response =
  ## 304: the same validators, no body. `std/httpserver` already omits the
  ## Content-Length for a 304. `cpNone` carries no validator, so it cannot
  ## answer 304 at all (respondAsset never asks for one).
  result = empty(304)
  if a.cache != cpNone:
    result.setHeader("Cache-Control", cacheControl(a.cache))
    result.setHeader("ETag", etagOf(a))

proc respondAsset*(x: Exchange; a: Asset) =
  ## The terminal: 304 when the client already has these bytes, 200 otherwise.
  if matchesIfNoneMatch(x, etagOf(a)):
    x.respond(notModified(a))
    return
  x.respond(assetBody(a))

proc assetHandler*(a: Asset): Handler =
  ## A factory, not a loop closure: each route owns its Asset.
  result = proc (x: Exchange) {.passive, closure.} =
    x.respondAsset(a)

# ---------------------------------------------------------------- the lookup --

func indexOfPath(a: Assets; path: string): int =
  ## The prefix is normalized once per lookup, not once per file.
  let prefix = assetPrefix(a.prefix)
  var i = 0
  while i < a.items.len:
    if prefix & a.items[i].target == path:
      return i
    inc i
  result = -1

func underPrefix(a: Assets; path: string): bool =
  let prefix = assetPrefix(a.prefix)
  result = path.len >= prefix.len and path.startsWith(prefix)

proc tryAssets*(x: Exchange; a: Assets): bool =
  ## The express-style terminal: if the request targets the asset prefix,
  ## answer it here. A declared file is served; anything else under the
  ## prefix is a plain problem+json 404. Returns false when the path is
  ## outside the prefix, so the caller keeps its own routing.
  ##
  ## Only GET/HEAD are handled; other verbs fall through on purpose, so the
  ## router (or the app) decides their status.
  if a.count == 0 or not a.underPrefix(x.req.path):
    return false
  let m = toUpperAscii(x.methodName())
  if m != "GET" and m != "HEAD":
    return false
  let i = a.indexOfPath(x.req.path)
  if i < 0:
    let f = notFound(x.methodName() & " " & x.req.path)
    x.respond(problemJson().render(x, f))
    return true
  x.respondAsset(a.items[i])
  result = true

# ------------------------------------------------------------------- the SPA --

func findAsset(a: Assets; name: string): int =
  var i = 0
  while i < a.items.len:
    if a.items[i].name == name:
      return i
    inc i
  result = -1

proc appendVary(r: var Response; token: string) =
  ## Add a token to an existing `Vary`, case-insensitively. Replacing the
  ## header would drop what an earlier middleware negotiated on.
  let current = r.headers.get("Vary")
  if current.len == 0:
    r.setHeader("Vary", token)
    return
  for part in current.split(','):
    if cmpIgnoreCase(part.strip(), token) == 0:
      return
  r.setHeader("Vary", current & ", " & token)

proc keepStagedHeaders(x: Exchange; res: var Response) =
  ## `respond` merged the headers staged before the 404 (a Set-Cookie, a
  ## request id, security headers) into `pending`. Replacing the body with
  ## the index must not drop them: only the headers the asset owns are reset.
  let owned = @["Content-Type", "Content-Length", "ETag", "Cache-Control",
                "Vary", "X-Content-Type-Options"]
  var i = 0
  while i < x.pending.headers.len:
    let name = x.pending.headers[i].name
    var assetOwned = false
    for o in owned:
      if cmpIgnoreCase(name, o) == 0:
        assetOwned = true
    if not assetOwned:
      res.headers.add(name, x.pending.headers[i].value)
    inc i

proc serveIndex(x: Exchange; page: Asset) =
  ## Replace the 404 the router already answered with the SPA document. The
  ## status and the headers are the asset's, including its validators; the
  ## headers staged before the 404 survive.
  var res = if matchesIfNoneMatch(x, etagOf(page)):
    notModified(page)
  else:
    assetBody(page)
  x.keepStagedHeaders(res)
  res.appendVary("Accept")
  x.pending = res

func spaFallback*(a: Assets; index = "index.html";
                  skip = "/assets/"): Middleware =
  ## A SPA answers every unmatched navigation with its index document. Only
  ## an unmatched 404 for a GET/HEAD that accepts HTML is rewritten: a route
  ## that answered 404 itself, a missing chunk under `skip` or a JSON call
  ## keeps its status. Mount it on the app; the router still owns the API and
  ## the assets:
  ##
  ##   .around(spaFallback(site)).mount(staticRouter(site))
  ##
  ## `skip` is the namespace of the build's files (Vite's "/assets/"): a 404
  ## under it is a missing file, never a client route. An empty `skip`
  ## disables the carve-out, so every unmatched navigation gets the index.
  ##
  ## The index is a declared asset of the same value, so its bytes, URL and
  ## validators are the ones that were hashed at boot.
  let i = findAsset(a, index)
  let found = i >= 0
  let skipPrefix = if skip.len > 0: assetPrefix(skip) else: ""
  var page = Asset(name: "")
  if found:
    page = a.items[i]
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      next(x)
      if found and not x.matched and x.pending.status == 404:
        let m = toUpperAscii(x.methodName())
        if m == "GET" or m == "HEAD":
          # The same URL answers the index or the 404 depending on Accept, so
          # the 404 has to vary too; otherwise a shared cache can replay the
          # JSON miss to a browser.
          x.pending.appendVary("Accept")
          if skipPrefix.len == 0 or not x.req.path.startsWith(skipPrefix):
            if toLowerAscii(x.header("Accept")).contains("text/html"):
              serveIndex(x, page)

# ---------------------------------------------------------------- the router --

proc staticRouter*(a: Assets): Router =
  ## One GET per declared file under `a.prefix`, as a group: a path outside
  ## it still falls through to the owning subtree's 404 and its middleware.
  ## The group speaks problem+json for its own faults, so a missing `.js`
  ## never renders a page. Mount it directly, `.mount(staticRouter(a))`: an
  ## explicit prefix would move the routes away from the URLs `url` produces.
  result = group(a.prefix)
  discard result.render(problemJson())
  let items = a.items
  for it in items:
    result = result.get("/" & it.target, assetHandler(it))

proc staticRouter*(dir: string; prefix = "/assets/";
                   naming = nmVerbatim): Router =
  ## A directory at boot. An absent directory is an empty mount (the dev
  ## case, where the bundler serves the files). A directory that exists but
  ## cannot be read is an empty mount too: this shortcut has no `Result` to
  ## return, so a caller that must see the error uses `assetsIn` and handles
  ## it. The production bundle is gated by the packager, which refuses to
  ## ship a missing `app.js`.
  case assetsIn(dir, prefix, naming)
  of Ok(a):
    result = staticRouter(a)
  of Err(e):
    result = group(prefix)
    discard result.render(problemJson())