import std/[syncio, strutils, result, assertions]
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

var g = newGraph()
let tags = newHttpTags()

let css = case assetsOf("tests/static", ["site.css"])
  of Ok(a): a
  of Err(e): raiseAssert("load: " & $e)

let built = case assetsIn("tests/static")
  of Ok(a): a
  of Err(e): raiseAssert("dir: " & $e)

proc mkReq(path: string; meth = "GET"; mt = TagId(0'u32);
           headers: seq[(string, string)] = @[]): Request =
  var hs = newSeq[Header]()
  for h in headers:
    hs.add Header(name: h[0], value: h[1])
  result = Request(meth: meth, methodTag: mt, path: path, query: "",
                   headers: hs, body: "", peer: "")

proc drive(h: Handler; path: string; meth = "GET"; mt = TagId(0'u32);
           headers: seq[(string, string)] = @[]): Exchange =
  let x = newExchange(mkReq(path, meth, mt, headers), resolver(g), tags)
  h(x)
  result = x

let site = drive(assetHandler(css.items[0]), css.url("site.css"))
eqInt(site.pending.status, 200, "asset status")
eqStr(site.pending.data, "body { color: #222; }\n", "asset bytes")
eqStr(site.pending.headers.get("Content-Type"), "text/css; charset=utf-8",
      "asset content type")
eqStr(site.pending.headers.get("X-Content-Type-Options"), "nosniff", "nosniff")
eqStr(site.pending.headers.get("Cache-Control"),
      "public, max-age=31536000, immutable", "hashed is immutable")
let etag = site.pending.headers.get("ETag")
check(etag.startsWith("W/\""), "weak etag")
check(etag.contains(css.items[0].digest), "etag carries the digest")

# Revalidation: the client already has these bytes.
let fresh = drive(assetHandler(css.items[0]), css.url("site.css"),
                  headers = @[("If-None-Match", etag)])
eqInt(fresh.pending.status, 304, "304 on matching etag")
eqInt(fresh.pending.data.len, 0, "304 has no body")
eqStr(fresh.pending.headers.get("ETag"), etag, "304 keeps the etag")

let star = drive(assetHandler(css.items[0]), css.url("site.css"),
                 headers = @[("If-None-Match", "*")])
eqInt(star.pending.status, 304, "304 on star")

let listed = drive(assetHandler(css.items[0]), css.url("site.css"),
                   headers = @[("If-None-Match", "W/\"other\", " & etag)])
eqInt(listed.pending.status, 304, "304 on a weak list")

let stale = drive(assetHandler(css.items[0]), css.url("site.css"),
                  headers = @[("If-None-Match", "W/\"other\"")])
eqInt(stale.pending.status, 200, "200 on another etag")

# A verbatim name is stable: it revalidates, it is not immutable.
let appJs = drive(assetHandler(built.items[0]), built.url("app.js"))
eqStr(appJs.pending.headers.get("Cache-Control"), "no-cache", "verbatim revalidates")
eqStr(appJs.pending.headers.get("Content-Type"), "text/javascript; charset=utf-8",
      "js content type")

# The express-style lookup.
let outside = newExchange(mkReq("/other"), resolver(g), tags)
eqBool(tryAssets(outside, built), false, "outside the prefix falls through")

let hit = newExchange(mkReq(built.url("app.js")), resolver(g), tags)
eqBool(tryAssets(hit, built), true, "declared asset handled")
eqInt(hit.pending.status, 200, "lookup status")

let miss = newExchange(mkReq("/assets/nope.js"), resolver(g), tags)
eqBool(tryAssets(miss, built), true, "unknown asset handled")
eqInt(miss.pending.status, 404, "unknown asset 404")
eqStr(miss.pending.headers.get("Content-Type"), "application/problem+json",
      "unknown asset is problem+json, never HTML")

let post = newExchange(mkReq("/assets/app.js", meth = "POST"), resolver(g), tags)
eqBool(tryAssets(post, built), false, "non-GET falls through")

let lookupHead = newExchange(
  mkReq("/assets/app.js", meth = "", mt = tag(mHead)), resolver(g), tags)
eqBool(tryAssets(lookupHead, built), true, "HEAD is served by the lookup")
eqInt(lookupHead.pending.status, 200, "HEAD lookup status")

# The string form is normalized, like the router's HEAD fallback.
let lowerHead = newExchange(mkReq("/assets/app.js", meth = "head"), resolver(g), tags)
eqBool(tryAssets(lowerHead, built), true, "lowercase head is served")

# The router: one GET per file, group renderer, subtree 404.
let app = stratus(newGraph()).mount(staticRouter(built))
let sealed = case app.seal()
  of Ok(s): s
  of Err(e): raiseAssert("seal: " & $e)

proc dispatchPath(s: Sealed; path: string; meth = "GET";
                  mt = TagId(0'u32)): Exchange =
  let x = newExchange(mkReq(path, meth, mt), resolver(g), tags)
  s.dispatch(x)
  result = x

let routed = dispatchPath(sealed, built.url("app.js"))
eqInt(routed.pending.status, 200, "router asset status")
eqStr(routed.pending.data, "console.log('app');\n", "router asset bytes")

# HEAD reaches the same route; the runtime suppresses the body on the wire.
let head = dispatchPath(sealed, built.url("app.js"), "", tag(mHead))
eqInt(head.pending.status, 200, "HEAD asset status")
eqStr(head.pending.headers.get("Content-Type"), "text/javascript; charset=utf-8",
      "HEAD asset headers")

let routed404 = dispatchPath(sealed, "/assets/nope.js")
eqInt(routed404.pending.status, 404, "router unknown asset 404")
eqStr(routed404.pending.headers.get("Content-Type"), "application/problem+json",
      "router unknown asset is problem+json")

let routedOutside = dispatchPath(sealed, "/nope")
eqInt(routedOutside.pending.status, 404, "outside prefix is a normal 404")

# A directory that does not exist mounts nothing (dev).
let emptyRouter = staticRouter("tests/static/does-not-exist")
let emptyApp = stratus(newGraph()).mount(emptyRouter)
let emptySealed = case emptyApp.seal()
  of Ok(s): s
  of Err(e): raiseAssert("empty seal: " & $e)
eqInt(dispatchPath(emptySealed, "/assets/app.js").pending.status, 404,
      "absent dir serves nothing")

# A SPA: the index document answers every navigation, assets keep their own
# status, and a missing chunk is never rewritten.
let spa = case assetsIn("tests/spa", "/")
  of Ok(a): a
  of Err(e): raiseAssert("spa: " & $e)

let spaApp = stratus(newGraph())
  .around(spaFallback(spa))
  .mount(staticRouter(spa))
let spaSealed = case spaApp.seal()
  of Ok(s): s
  of Err(e): raiseAssert("spa seal: " & $e)

proc spaDrive(path: string; accept = "*/*"; meth = "GET";
              mt = TagId(0'u32); headers: seq[(string, string)] = @[]): Exchange =
  var hs = @[("Accept", accept)]
  for h in headers:
    hs.add h
  let x = newExchange(mkReq(path, meth, mt, hs), resolver(g), tags)
  spaSealed.dispatch(x)
  result = x

let spaJs = spaDrive("/assets/app.js")
eqInt(spaJs.pending.status, 200, "spa asset status")
eqStr(spaJs.pending.headers.get("Content-Type"),
      "text/javascript; charset=utf-8", "spa asset type")

let spaRoot = spaDrive("/", "text/html")
eqInt(spaRoot.pending.status, 200, "spa root is the index")
check(spaRoot.pending.data.contains("id=\"root\""), "spa root document")
eqStr(spaRoot.pending.headers.get("Content-Type"), "text/html; charset=utf-8",
      "spa index type")
eqStr(spaRoot.pending.headers.get("Vary"), "Accept", "spa index varies on accept")

let spaRoute = spaDrive("/users/42", "text/html")
eqInt(spaRoute.pending.status, 200, "client route is the index")
check(spaRoute.pending.data.contains("id=\"root\""), "client route document")

let spaApi = spaDrive("/users/42", "application/json")
eqInt(spaApi.pending.status, 404, "a JSON miss stays 404")
eqStr(spaApi.pending.headers.get("Content-Type"), "application/problem+json",
      "a JSON miss is problem+json")
eqStr(spaApi.pending.headers.get("Vary"), "Accept",
      "the 404 varies too: the same URL can answer the index")

let spaChunk = spaDrive("/assets/missing.js")
eqInt(spaChunk.pending.status, 404, "a missing chunk stays 404")

# Even a navigation-flavored Accept does not turn a missing chunk into the
# document: the build namespace is not a client route.
let spaChunkHtml = spaDrive("/assets/missing.js", "text/html")
eqInt(spaChunkHtml.pending.status, 404, "a missing chunk stays 404 with html")

# A route that answered 404 itself is not rewritten either: the fallback is
# for unmatched paths, not for every 404 the app chose.
proc apiMiss(x: Exchange) {.passive.} =
  x.respond(problemJson().render(x, notFound("GET /api/users/9")))

let apiReq = newExchange(
  mkReq("/api/users/9", headers = @[("Accept", "text/html")]), resolver(g), tags)
apiReq.matched = true               # the router matched this route
let apiChain = spaFallback(spa)(apiMiss)
apiChain(apiReq)
eqInt(apiReq.pending.status, 404, "an answered 404 is not the document")

let spaHead = spaDrive("/users/42", "text/html", "", tag(mHead))
eqInt(spaHead.pending.status, 200, "HEAD SPA navigation")

# Accept is a media-range list, and the match is case-insensitive.
let spaMixed = spaDrive("/users/42", "TEXT/HTML, */*;q=0.8")
eqInt(spaMixed.pending.status, 200, "accept list and case")

# A header staged before the 404 (a cookie, a request id) survives the
# rewrite: replacing the body must not drop the response's other headers.
proc stagedMiss(x: Exchange) {.passive.} =
  x.pending.headers.add("Set-Cookie", "sid=1")
  x.respond(problemJson().render(x, notFound("GET /users/42")))

let stagedReq = newExchange(
  mkReq("/users/42", headers = @[("Accept", "text/html")]), resolver(g), tags)
let stagedChain = spaFallback(spa)(stagedMiss)
stagedChain(stagedReq)
eqInt(stagedReq.pending.status, 200, "staged header status")
eqStr(stagedReq.pending.headers.get("Set-Cookie"), "sid=1",
      "staged headers survive the rewrite")
eqStr(stagedReq.pending.headers.get("Vary"), "Accept", "rewritten index varies")

# An index that was not declared cannot be served: the fallback stays inert
# instead of answering with empty bytes.
let noIndex = case assetsIn("tests/static", "/")
  of Ok(a): a
  of Err(e): raiseAssert("no-index load: " & $e)
let noIndexReq = newExchange(
  mkReq("/users/42", headers = @[("Accept", "text/html")]), resolver(g), tags)
let noIndexChain = spaFallback(noIndex)(stagedMiss)
noIndexChain(noIndexReq)
eqInt(noIndexReq.pending.status, 404, "absent index leaves the 404")

let spaEtag = spaRoot.pending.headers.get("ETag")
check(spaEtag.len > 0, "spa index has an etag")
let spaFresh = spaDrive("/users/42", "text/html",
                        headers = @[("If-None-Match", spaEtag)])
eqInt(spaFresh.pending.status, 304, "spa index revalidates")

finish()