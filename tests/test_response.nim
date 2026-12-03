import std/[syncio]
import std/streamio
import stratus/http/types
import ./harness

# empty
let e = empty()
eqInt(e.status, 204, "empty status")
check(e.body == bkEmpty, "empty body kind")

# text
let t = text("hello")
eqInt(t.status, 200, "text status")
check(t.body == bkBytes, "text body kind")
eqStr(t.data, "hello", "text data")
eqStr(t.headers.get("content-type"), "text/plain; charset=utf-8", "text content type")

# json
let j = json("{\"ok\":true}", 201)
eqInt(j.status, 201, "json status")
eqStr(j.headers.get("content-type"), "application/json; charset=utf-8", "json content type")

# withHeader
let w = text("x").withHeader("X-Test", "1")
eqStr(w.headers.get("x-test"), "1", "withHeader")

# upgrade
let u = upgrade("websocket")
eqInt(u.status, 101, "upgrade status")
check(u.body == bkUpgrade, "upgrade body kind")
eqStr(u.proto, "websocket", "upgrade proto")

# stream: a Reader, not a callback
var s = stream(openReader("abc"), 200, "text/plain")
eqInt(s.status, 200, "stream status")
check(s.body == bkStream, "stream body kind")
eqStr(s.headers.get("content-type"), "text/plain", "stream content type")
var buf: array[16, char] = default(array[16, char])
try:
  let n = read(s.src, buf)
  eqInt(n, 3, "stream read count")
except:
  check(false, "stream read raised")
var got = ""
got.add buf[0]
got.add buf[1]
got.add buf[2]
eqStr(got, "abc", "stream bytes")

finish()
