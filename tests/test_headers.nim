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

finish()
