import std/[syncio, strutils, result, assertions]
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

var g = newGraph()
let tags = newHttpTags()

proc fresh(path = "/"): Exchange =
  newExchange(Request(meth: "GET", methodTag: TagId(0'u32), path: path,
                      query: "", headers: newSeq[Header](), body: "",
                      peer: ""),
              resolver(g), tags)

# A static page: one representation.
let html = document("<h1>hola</h1>")
let doc = intoResponse(html)
eqInt(doc.status, 200, "document status")
eqStr(doc.data, "<h1>hola</h1>", "document bytes")
eqStr(doc.headers.get("Content-Type"), "text/html; charset=utf-8", "html type")
eqStr(doc.headers.get("X-Content-Type-Options"), "nosniff", "nosniff on pages")
eqStr(doc.headers.get("Vary"), "", "no vary by default")

# A dynamic page: the machine representation of the same value.
let dataPage = intoResponse(representation("{\"component\":\"Home\"}"))
eqStr(dataPage.headers.get("Content-Type"), "application/json; charset=utf-8",
      "json type")
eqStr(dataPage.data, "{\"component\":\"Home\"}", "json bytes")

# Negotiation metadata is deduplicated, case-insensitively.
let varied = document("x").withVary("X-Inertia").withVary("x-inertia")
eqStr(intoResponse(varied).headers.get("Vary"), "X-Inertia", "vary dedupe")

let two = document("x").withVary("X-Inertia").withVary("Accept")
eqStr(intoResponse(two).headers.get("Vary"), "X-Inertia, Accept", "vary order")

# Custom headers travel; the canonical ones are set last.
let custom = document("x", 201).withHeader("X-Demo", "1").withStatus(202)
let customR = intoResponse(custom)
eqInt(customR.status, 202, "withStatus")
eqStr(customR.headers.get("X-Demo"), "1", "custom header")

# The terminal: a View is IntoResponse, so x.respond(view) is the same verb
# folio already uses for a Doc.
let x = fresh()
x.respond(document("<p>ok</p>"))
eqInt(x.pending.status, 200, "respond(view) status")
eqStr(x.pending.data, "<p>ok</p>", "respond(view) body")

# viewFaults: one seam for both backends.
let faultPage = viewFaults(proc (x: Exchange; f: Fault): View {.closure.} =
  document(titleOf(f), statusOf(f)))
let y = fresh("/missing")
y.renderer = faultPage
y.fail(notFound("GET /missing"))
eqInt(y.pending.status, 404, "fault status")
eqStr(y.pending.data, "Not Found", "fault page")

finish()