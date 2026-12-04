import std/[syncio, assertions, strutils]
import std/result
import std/http/httpmsg
import vessel
import stratus/http

{.feature: "assumeSync".}

var checks = 0
proc check(cond: bool; what: string) =
  inc checks
  if not cond: raiseAssert("FAIL: " & what)

proc listUsers(x: Exchange) {.passive.} =
  x.respond(text("users"))

proc getUser(x: Exchange) {.passive.} =
  let id = x.get(Path[int](name: "id"))
  if id <= 0:
    x.fail(invalid("id", "must be positive"))
  else:
    x.respond(text("user " & $id))

proc health(x: Exchange) {.passive.} =
  x.respond(text("ok"))

var g = newGraph()
let tags = newHttpTags()

let app = stratus(g)
  .mount("/api", routes()
    .render(problemJson())
    .get("/users", listUsers)
    .get("/users/:id", getUser))
  .mount("/internal", routes()
    .render(faultText())
    .get("/health", health))

proc sealOrDie(a: App): Sealed =
  case a.seal()
  of Ok(s): result = s
  of Err(e): raiseAssert("seal failed: " & $e)

let sealed = sealOrDie(app)
check(sealed.routeCount == 3, "three routes")
let man = sealed.manifest
check(man.routes.len == 3, "manifest has three routes")

proc mkRequest(meth, path: string): Request =
  Request(meth: meth, methodTag: TagId(0'u32), path: path, query: "",
          headers: newSeq[Header](), body: "", peer: "")

proc drive(s: Sealed; meth, path: string): Exchange =
  let x = newExchange(mkRequest(meth, path), resolver(g), tags)
  s.dispatch(x)
  result = x

# route match
let a = drive(sealed, "GET", "/api/users")
check(a.pending.status == 200, "list users")
check(a.pending.data == "users", "list users body")

# path param
let b = drive(sealed, "GET", "/api/users/7")
check(b.pending.status == 200, "get user")
check(b.pending.data == "user 7", "get user body")

# fault -> problem+json in /api
let c = drive(sealed, "GET", "/api/nope")
check(c.pending.status == 404, "api 404 status")
check(c.pending.headers.get("content-type") == "application/problem+json", "api 404 type")

# the same Fault -> text in /internal
let d = drive(sealed, "GET", "/internal/nope")
check(d.pending.status == 404, "internal 404 status")
check(d.pending.headers.get("content-type") == "text/plain; charset=utf-8", "internal 404 type")
check(d.pending.data.startsWith("Not Found"), "internal 404 body")

# invalid fault from a handler
let e = drive(sealed, "GET", "/api/users/0")
check(e.pending.status == 422, "invalid status")

# method mismatch
let f = drive(sealed, "POST", "/api/users")
check(f.pending.status == 404, "method mismatch")

echo "ok: " & $checks & " checks"
