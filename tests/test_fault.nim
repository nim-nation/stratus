import std/[syncio, strutils]
import std/http/httpmsg
import vessel
import stratus/http/types
import stratus/http/exchange
import ./harness

{.feature: "assumeSync".}

var g = newGraph()
let tags = newHttpTags()
let x = newExchange(
  Request(meth: "GET", methodTag: TagId(0'u32), path: "/", query: "",
          headers: newSeq[Header](), body: "", peer: ""),
  resolver(g), tags)

# Every kind has a status, a title and a detail.
let nf = notFound("user 42")
eqInt(statusOf(nf), 404, "notFound status")
eqStr(titleOf(nf), "Not Found", "notFound title")
eqStr(detailOf(nf), "user 42", "notFound detail")

let un = unauthenticated("no token")
eqInt(statusOf(un), 401, "unauthenticated status")
eqStr(detailOf(un), "no token", "unauthenticated detail")

let fb = forbidden("admin only")
eqInt(statusOf(fb), 403, "forbidden status")
eqStr(detailOf(fb), "admin only", "forbidden detail")

let iv = invalid("id", "must be positive")
eqInt(statusOf(iv), 422, "invalid status")
eqStr(detailOf(iv), "id: must be positive", "invalid detail")

let cf = conflict("already exists")
eqInt(statusOf(cf), 409, "conflict status")

let tm = tooMany(1500)
eqInt(statusOf(tm), 429, "tooMany status")
eqStr(detailOf(tm), "retry after 1500ms", "tooMany detail")

let tl = tooLarge(1024)
eqInt(statusOf(tl), 413, "tooLarge status")
eqStr(detailOf(tl), "body exceeds 1024 bytes", "tooLarge detail")

let it = internal("trace-1")
eqInt(statusOf(it), 500, "internal status")
eqStr(detailOf(it), "trace-1", "internal detail")

# problemJson: RFC 9457 shape and escaping.
let r = problemJson().render(x, iv)
eqInt(r.status, 422, "problem status")
eqStr(r.headers.get("content-type"), "application/problem+json", "problem content type")
check(r.data.contains("\"title\":\"Invalid\""), "problem title")
check(r.data.contains("\"status\":422"), "problem status field")
check(r.data.contains("id: must be positive"), "problem detail")

let quoted = problemJson().render(x, invalid("name", "say \"hi\""))
check(quoted.data.contains("say \\\"hi\\\""), "problem escapes quotes")

let slashed = problemJson().render(x, invalid("p", "a\\b"))
check(slashed.data.contains("a\\\\b"), "problem escapes backslash")

let newlined = problemJson().render(x, invalid("p", "a\nb"))
check(newlined.data.contains("a\\nb"), "problem escapes newline")

# The same Fault, another representation.
let txt = faultText().render(x, nf)
eqInt(txt.status, 404, "text renderer status")
eqStr(txt.data, "Not Found: user 42", "text renderer body")
eqStr(txt.headers.get("content-type"), "text/plain; charset=utf-8", "text renderer type")

finish()
