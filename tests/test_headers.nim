import std/[syncio]
import stratus/http/types
import ./harness

var h = newSeq[Header]()
h.add("Content-Type", "text/plain")
eqStr(h.get("content-type"), "text/plain", "get is case-insensitive")
eqStr(h.get("CONTENT-TYPE"), "text/plain", "get folds upper case")
eqStr(h.get("missing"), "", "missing header is empty")
check(h.has("content-type"), "has present")
check(not h.has("x-missing"), "has absent")

# Duplicates: get answers the first, as HTTP does for most headers.
h.add("X-A", "1")
h.add("x-a", "2")
eqStr(h.get("x-a"), "1", "first duplicate wins")

# setHeader replaces in place.
h.setHeader("x-a", "3")
eqStr(h.get("X-A"), "3", "setHeader replaces")
eqInt(h.len, 3, "setHeader did not append")

# setHeader appends when the name is absent.
h.setHeader("X-B", "4")
eqInt(h.len, 4, "setHeader appends when absent")
eqStr(h.get("x-b"), "4", "appended value")

# getAll keeps every value, unlike get.
h.add("Set-Cookie", "a=1")
h.add("set-cookie", "b=2")
let all = h.getAll("SET-COOKIE")
eqInt(all.len, 2, "getAll counts duplicates")
eqStr(all[0], "a=1", "getAll keeps order 1")
eqStr(all[1], "b=2", "getAll keeps order 2")
eqInt(h.getAll("missing").len, 0, "getAll empty when absent")

# Presence is not the same as a non-empty value.
h.add("X-Empty", "")
eqBool(h.has("x-empty"), true, "has present with an empty value")


block removeHeader:
  var h2: Headers = @[]
  h2.add("X-A", "1")
  h2.add("x-a", "2")
  h2.add("X-B", "3")
  h2.removeHeader("x-a")
  eqInt(h2.len, 2, "removeHeader drops one")
  eqStr(h2.get("X-A"), "2", "removeHeader keeps later duplicate")
  eqStr(h2.get("X-B"), "3", "removeHeader keeps others")
  h2.removeHeader("missing")
  eqInt(h2.len, 2, "removeHeader ignores absent")

  var r = text("x")
  r.setHeader("Location", "/next")
  r.removeHeader("location")
  eqStr(r.headers.get("Location"), "", "response removeHeader")
finish()
