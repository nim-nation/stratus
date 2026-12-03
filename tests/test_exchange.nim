import std/[syncio, assertions, strutils]
import std/http/httpmsg
import stratus/dep
import stratus/http/types
import stratus/http/exchange

{.feature: "assumeSync".}

var checks = 0
proc check(cond: bool; what: string) =
  inc checks
  if not cond: raiseAssert("FAIL: " & what)

proc mkReq(): Request =
  Request(meth: "GET", methodTag: TagId(0'u32), path: "/users/7",
          query: "a=1&b=hello%20world", headers: newSeq[Header](),
          body: "payload", peer: "127.0.0.1")

var g = newGraph()
let r = resolver(g)
let tags = newHttpTags()
let x = newExchange(mkReq(), r, tags)

# respond once
x.respond(text("hello"))
check(x.isAnswered, "answered")
check(x.pending.status == 200, "status")
check(x.pending.data == "hello", "body")

# second answer is ignored
x.respond(text("again", 500))
check(x.pending.status == 200, "first answer wins")

# path / query / body / header
x.params = @[("id", "7")]
check(x.pathInt("id") == 7, "path int")
check(x.pathParam("id") == "7", "path string")
check(x.queryParam("a") == "1", "query a")
check(x.queryParam("b") == "hello world", "query decode")
check(x.bodyText() == "payload", "body")

# extractors
check(x.get(Path[int](name: "id")) == 7, "Path[int]")
check(x.get(Path[string](name: "id")) == "7", "Path[string]")
check(x.get(Query[int](name: "a")) == 1, "Query[int]")
check(x.get(Query[string](name: "b")) == "hello world", "Query[string]")
check(x.get(Body(limit: 1024)) == "payload", "Body")

# fail uses the mounted renderer
let y = newExchange(mkReq(), r, tags)
y.fail(notFound("user"))
check(y.pending.status == 404, "fail status")
check(y.pending.data.contains("user"), "fail body")

echo "ok: " & $checks & " checks"
