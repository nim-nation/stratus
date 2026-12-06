import std/[syncio, assertions, strutils]
import std/http/httpmsg
import vessel
import stratus/http
import jot
import ./harness

{.feature: "assumeSync".}

var g = newGraph()
let tags = newHttpTags()

proc mkReq(headers: seq[(string, string)]; path, query: string): Request =
  var hs = newSeq[Header]()
  var i = 0
  while i < headers.len:
    hs.add Header(name: headers[i][0], value: headers[i][1])
    inc i
  result = Request(meth: "GET", methodTag: TagId(0'u32), path: path,
                   query: query, headers: hs, body: "", peer: "")

proc drive(ia: Inertia; p: Page; headers: seq[(string, string)];
           path = "/home"; query = ""): Exchange =
  let x = newExchange(mkReq(headers, path, query), resolver(g).child(), tags)
  respondPage(x, ia, p)
  result = x

let ia = inertia(version = "v1", title = "Nimony × drift")

block htmlShell:
  let x = drive(ia, page("Home").put("count", 1), @[])
  eqInt(x.pending.status, 200, "shell status")
  check(x.pending.headers.get("Content-Type").contains("text/html"), "shell content type")
  eqStr(x.pending.headers.get("Vary"), "X-Inertia", "shell vary")
  eqInt(x.pending.headers.get("X-Inertia").len, 0, "shell is not an inertia response")
  check(x.pending.data.contains("<!doctype html>"), "shell doctype")
  check(x.pending.data.contains("<script data-page=\"app\" type=\"application/json\">"), "shell page script")
  check(x.pending.data.contains("<div id=\"app\"></div>"), "shell mount point")
  check(x.pending.data.contains("src=\"/src/views/app.tsx\""), "shell entry")
  check(x.pending.data.contains("\"component\":\"Home\""), "shell has the page")
  check(x.pending.data.contains("<title>Nimony × drift</title>"), "shell title")

block htmlTitle:
  let x = drive(ia, page("Home").withTitle("Sign <up> & go"), @[])
  check(x.pending.data.contains("<title>Sign &lt;up&gt; &amp; go</title>"), "title escaped")

block scriptEscaping:
  let x = drive(ia, page("Home").put("evil", "</script><script>alert(1)</script>"), @[])
  check(not x.pending.data.contains("</script><script>"), "payload cannot close the script")
  check(x.pending.data.contains("\\u003c/script"), "angle brackets escaped")

block jsonResponse:
  let x = drive(ia, page("Home").put("count", 1), @[("X-Inertia", "true")])
  eqStr(x.pending.headers.get("X-Inertia"), "true", "json x-inertia")
  check(x.pending.headers.get("Content-Type").contains("application/json"), "json content type")
  check(x.pending.data.startsWith("{"), "json body")

block customRoot:
  let custom = rootTemplate(proc (ctx: RootContext): string {.closure.} =
    "<html><head><title>" & ctx.title & "</title></head>" &
    "<body data-url=\"" & ctx.url & "\">" &
    "<script data-page=\"" & ctx.id & "\" type=\"application/json\">" &
    ctx.pageJson & "</script>" &
    "<main id=\"app\"></main>" &
    "<script type=\"module\" src=\"" & ctx.entry & "\"></script>" &
    "</body></html>")
  let ia2 = inertia(version = "v1", title = "Custom")
    .withRoot(custom)
  let x = drive(ia2, page("Home").withUrl("/home?tab=1"), @[], "/home", "tab=1")
  check(x.pending.data.contains("<main id=\"app\"></main>"), "custom root used")
  check(x.pending.data.contains("data-url=\"/home?tab=1\""), "custom root url")
  check(not x.pending.data.contains("<div id=\"app\">"), "default root not used")
  check(ia2.root.render(RootContext(id: "app", entry: "/e.js", title: "t",
                                    url: "/", pageJson: "{}")).len > 0,
        "custom root renderer callable")

block withShared:
  let ia3 = inertia(version = "v1").withShared(@[
    sharedValue("app", "Nimony")])
  let x = drive(ia3, page("Home"), @[("X-Inertia", "true")])
  check(x.pending.data.contains("\"app\":\"Nimony\""), "withShared value")

block unboundAdapter:
  # The handler terminal needs the middleware (or a manual binding). Without
  # it the wiring bug is a 500, not a silent page with an empty version.
  let x = newExchange(mkReq(@[], "/home", ""), resolver(g).child(), tags)
  respondPage(x, page("Home"))
  eqInt(x.pending.status, 500, "unbound adapter status")
  check(x.pending.data.contains("Internal Server Error"),
        "unbound adapter is a safe 500")
  check(not x.pending.data.contains("adapter not bound"),
        "unbound adapter detail stays out of the response")

block boundAdapter:
  # The terminal reads the request-scoped binding, not a module-global.
  let x = newExchange(mkReq(@[], "/home", ""), resolver(g).child(), tags)
  x.scope.bindLocal(kInertia, inertia(version = "v2", title = "Bound"))
  respondPage(x, page("Home").put("count", 1))
  eqInt(x.pending.status, 200, "bound adapter status")
  check(x.pending.data.contains("\"version\":\"v2\""), "bound adapter version")
  check(x.pending.data.contains("<title>Bound</title>"), "bound adapter title")


block nonce:
  let iaNonce = inertia(version = "v1", nonce = "abc123")
  let x = drive(iaNonce, page("Home"), @[])
  check(x.pending.data.contains("nonce=\"abc123\""), "shell nonce")
  check(x.pending.data.contains("data-page=\"app\" type=\"application/json\" nonce=\"abc123\""),
        "page script nonce")
  check(x.pending.data.contains("src=\"/src/views/app.tsx\" nonce=\"abc123\""),
        "entry nonce")
finish()
