import std/[syncio, assertions, strutils]
import std/streamio
import stratus/http/types

{.feature: "assumeSync".}

var checks = 0
proc check(cond: bool; what: string) =
  inc checks
  if not cond: raiseAssert("FAIL: " & what)

# text / json / empty
let t = text("hello")
check(t.status == 200, "text status")
check(t.body == bkBytes, "text body kind")
check(t.data == "hello", "text data")
check(t.headers.get("content-type") == "text/plain; charset=utf-8", "text content-type")

let j = json("{\"ok\":true}", 201)
check(j.status == 201, "json status")
check(j.headers.get("Content-Type") == "application/json; charset=utf-8", "json content-type")

let e = empty()
check(e.status == 204, "empty status")
check(e.body == bkEmpty, "empty kind")

# fault: semantics vs representation
let f = notFound("user 42")
check(f.kind == NotFound, "fault kind")
check(statusOf(f) == 404, "fault status")
check(detailOf(f) == "user 42", "fault detail")

let pj = problemJson()
let r = pj(f)
check(r.status == 404, "problem status")
check(r.headers.get("content-type") == "application/problem+json", "problem type")
check(r.data.contains("\"status\":404"), "problem body status")
check(r.data.contains("user 42"), "problem body detail")

let ft = faultText()
let r2 = ft(f)
check(r2.status == 404, "text renderer status")
check(r2.data == "Not Found: user 42", "text renderer body")

# IntoResponse
check(intoResponse("x").data == "x", "intoResponse string")
check(intoResponse(7).data == "7", "intoResponse int")
check(intoResponse(true).data == "true", "intoResponse bool")

# streaming value (move-only Reader)
let s = stream(openReader("abc"), 200, "text/plain")
check(s.body == bkStream, "stream kind")
check(s.headers.get("content-type") == "text/plain", "stream type")

echo "ok: " & $checks & " checks"
