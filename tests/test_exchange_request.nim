import std/[syncio]
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

proc mkReq(): Request =
  Request(meth: "GET", methodTag: TagId(0'u32), path: "/users/7",
          query: "a=1&b=hello%20world&c=x+y&bad=nope",
          headers: @[Header(name: "X-Test", value: "yes")],
          body: "payload", peer: "127.0.0.1")

var g = newGraph()
let tags = newHttpTags()
let x = newExchange(mkReq(), resolver(g), tags)
x.params = @[("id", "7")]

eqInt(x.pathInt("id"), 7, "path int")
eqStr(x.pathParam("id"), "7", "path string")
eqInt(x.pathInt("missing"), -1, "missing path int")
eqStr(x.pathParam("missing"), "", "missing path string")

eqStr(x.queryParam("a"), "1", "query a")
eqStr(x.queryParam("b"), "hello world", "query percent decode")
eqStr(x.queryParam("c"), "x+y", "query plus is not space")
eqStr(x.queryParam("missing"), "", "missing query")
eqInt(x.queryParam("bad").len, 4, "raw bad value")

eqStr(x.header("x-test"), "yes", "header is case-insensitive")
eqStr(x.header("X-Test"), "yes", "header exact")
eqStr(x.header("missing"), "", "missing header")
eqStr(x.bodyText(), "payload", "body")

# Multiple values are visible through headerAll.
let multi = newExchange(
  Request(meth: "GET", methodTag: TagId(0'u32), path: "/", query: "",
          headers: @[Header(name: "Cookie", value: "a=1"),
                     Header(name: "cookie", value: "b=2")],
          body: "", peer: ""),
  resolver(g), tags)
let cookies = multi.headerAll("Cookie")
eqInt(cookies.len, 2, "headerAll counts cookie lines")
eqStr(cookies[0], "a=1", "headerAll order 1")
eqStr(cookies[1], "b=2", "headerAll order 2")

let tagged = newExchange(
  Request(meth: "", methodTag: tag(mGet), path: "/", query: "",
          headers: newSeq[Header](), body: "", peer: ""),
  resolver(g), tags)
eqStr(tagged.methodName(), "GET", "methodName from TagId")

eqInt(x.get(Path[int](name: "id")), 7, "Path[int]")
eqStr(x.get(Path[string](name: "id")), "7", "Path[string]")
eqInt(x.get(Query[int](name: "a")), 1, "Query[int]")
eqInt(x.get(Query[int](name: "bad")), -1, "Query[int] invalid")
eqStr(x.get(Query[string](name: "b")), "hello world", "Query[string]")
eqStr(x.get(Body(limit: 1024)), "payload", "Body")

finish()
