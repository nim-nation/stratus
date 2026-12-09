import std/[syncio, strutils, result, assertions]
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

var g = newGraph()
let tags = newHttpTags()

proc home(x: Exchange) {.passive.} =
  x.respond(page("Home").put("message", "hola"))

let ia = inertia(version = "1", title = "UI", entry = "/assets/app.js",
                 ui = "tests/static")

# The adapter read the build and derived its stylesheets.
eqInt(ia.ui.count, 3, "adapter serves the build")
eqStr(ia.styles.join(","), "/assets/site.css", "build css is linked")

let app = stratus(g)
  .around(inertiaMiddleware(ia))
  .mount("/", routes().get("/", home))

let sealed = case app.seal()
  of Ok(s): s
  of Err(e): raiseAssert("seal: " & $e)

proc drive(path: string; headers: seq[(string, string)] = @[];
           meth = "GET"; mt = TagId(0'u32)): Exchange =
  var hs = newSeq[Header]()
  for h in headers:
    hs.add Header(name: h[0], value: h[1])
  let req = Request(meth: meth, methodTag: mt, path: path,
                    query: "", headers: hs, body: "", peer: "")
  let x = newExchange(req, resolver(g).child(), tags)
  sealed.dispatch(x)
  result = x

# A browser navigation gets the shell, with the CSS the build produced.
let shell = drive("/")
eqInt(shell.pending.status, 200, "shell status")
check(shell.pending.data.contains("data-page=\"app\""), "shell page script")
check(shell.pending.data.contains("src=\"/assets/app.js\""), "shell entry")
check(shell.pending.data.contains("href=\"/assets/site.css\""), "shell stylesheet")
eqStr(shell.pending.headers.get("Vary"), "X-Inertia", "shell varies")

# The same page as an Inertia visit: the machine representation.
let visit = drive("/", @[("X-Inertia", "true"), ("X-Inertia-Version", "1")])
eqInt(visit.pending.status, 200, "visit status")
eqStr(visit.pending.headers.get("Content-Type"), "application/json; charset=utf-8",
      "visit json")
eqStr(visit.pending.headers.get("X-Inertia"), "true", "visit header")

# The adapter serves its own build: same content type and bytes as folio.
let js = drive("/assets/app.js")
eqInt(js.pending.status, 200, "ui asset status")
eqStr(js.pending.data, "console.log('app');\n", "ui asset bytes")
eqStr(js.pending.headers.get("Content-Type"), "text/javascript; charset=utf-8",
      "ui asset type")
eqStr(js.pending.headers.get("Cache-Control"), "no-cache", "verbatim revalidates")
eqStr(js.pending.headers.get("Vary"), "", "assets are not negotiated")

# A missing chunk is a plain 404, not the Inertia Error page.
let miss = drive("/assets/nope.js")
eqInt(miss.pending.status, 404, "missing chunk 404")
eqStr(miss.pending.headers.get("Content-Type"), "application/problem+json",
      "missing chunk is problem+json")
check(not miss.pending.data.contains("component"), "missing chunk is not a page")

# HEAD and revalidation go through the same asset terminal as a GET.
let head = drive("/assets/app.js", meth = "", mt = tag(mHead))
eqInt(head.pending.status, 200, "HEAD ui asset")
eqStr(head.pending.headers.get("Content-Type"),
      "text/javascript; charset=utf-8", "HEAD ui asset type")
let headMiss = drive("/assets/nope.js", meth = "", mt = tag(mHead))
eqInt(headMiss.pending.status, 404, "HEAD missing chunk 404")

let jsEtag = js.pending.headers.get("ETag")
check(jsEtag.len > 0, "ui asset has an etag")
let notMod = drive("/assets/app.js", @[("If-None-Match", jsEtag)])
eqInt(notMod.pending.status, 304, "ui asset revalidates")
eqStr(notMod.pending.headers.get("ETag"), jsEtag, "304 keeps the etag")
eqStr(notMod.pending.headers.get("Cache-Control"), "no-cache",
      "304 keeps the cache policy")

# An explicit stylesheet joins the build's CSS, once.
let withExtra = inertia(version = "1", ui = "tests/static",
                        styles = @["/assets/site.css", "/theme.css"])
eqStr(withExtra.styles.join(","), "/assets/site.css,/theme.css",
      "explicit styles dedupe against the build")

# Inertia without a build: no styles, nothing served, dev intact.
let dev = inertia(version = "1", entry = "/src/views/app.tsx")
eqInt(dev.styles.len, 0, "dev has no build css")
eqInt(dev.ui.count, 0, "dev serves nothing")

finish()