import std/[syncio, assertions, strutils]
import std/result
import std/http/httpmsg
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

proc okH(x: Exchange) {.passive.} =
  x.respond(text("ok"))

proc sealErr(a: App): SealError =
  case a.seal()
  of Ok(s):
    raiseAssert("seal should have failed")
    result = SealError()
  of Err(e):
    result = e

proc sealOrDie(a: App): Sealed =
  case a.seal()
  of Ok(s): result = s
  of Err(e): raiseAssert("seal failed: " & $e)

# Exact duplicate.
var g1 = newGraph()
let e1 = sealErr(stratus(g1).mount("/", routes().get("/x", okH).get("/x", okH)))
check(e1.kind == seRouter, "duplicate is a router error")
check(e1.router.kind == reDuplicateRoute, "duplicate route kind")
eqStr(e1.router.meth, "GET", "duplicate method")
eqStr(e1.router.path, "/x", "duplicate path")
eqStr($e1.router, "duplicate route: GET /x", "router error renders")

# Duplicate across mounts: the flattened path is what counts.
var g2 = newGraph()
let e2 = sealErr(stratus(g2)
  .mount("/api", routes().get("/users", okH))
  .mount("/", routes().get("/api/users", okH)))
eqStr(e2.router.path, "/api/users", "duplicate across mounts")

# Same path, different methods coexist.
var g3 = newGraph()
let both = stratus(g3).mount("/", routes().get("/x", okH).post("/x", okH))
eqInt(sealOrDie(both).routeCount, 2, "different methods coexist")

# Duplicate :param name in one pattern.
var g4 = newGraph()
let e4 = sealErr(stratus(g4).mount("/", routes().get("/u/:id/:id", okH)))
check(e4.router.kind == reDuplicateParam, "duplicate param kind")
eqStr(e4.router.param, "id", "duplicate param name")
eqStr(e4.router.path, "/u/:id/:id", "duplicate param path")

# :params live in route patterns, not in group/mount prefixes: the 404
# fallback matches prefixes as strings, not through the trie.
var gp = newGraph()
let ep = sealErr(stratus(gp)
  .mount(group("/tenants/:tenant").get("/users", okH)))
check(ep.kind == seRouter, "prefix param is a router error")
check(ep.router.kind == reParamInPrefix, "prefix param kind")
eqStr(ep.router.param, "tenant", "prefix param name")
eqStr(ep.router.path, "/tenants/:tenant", "prefix param prefix")
check(($ep.router).contains("prefixes are static"), "prefix param hint")

var gm = newGraph()
let em = sealErr(stratus(gm)
  .mount("/tenants/:tenant", routes().get("/users", okH)))
check(em.router.kind == reParamInPrefix, "mount prefix param kind")

# The trie has one :param child per node, so these are the same shape and
# the second route would be unreachable.
var gs = newGraph()
let es = sealErr(stratus(gs).mount("/", routes()
  .get("/users/:id", okH)
  .get("/users/:userId", okH)))
check(es.router.kind == reDuplicateRoute, "same shape duplicate kind")
check(($es.router).contains("conflicts with"), "same shape conflict message")
check(($es.router).contains("/users/:id"), "same shape existing path")

# Same shape with different methods is allowed.
var gd = newGraph()
let bothShapes = stratus(gd).mount("/", routes()
  .get("/u/:id", okH)
  .post("/u/:userId", okH))
eqInt(sealOrDie(bothShapes).routeCount, 2, "same shape different methods")

# Mount cycles are a seal error, not infinite recursion.
var gc = newGraph()
let ca = group("/a")
let cb = group("/b")
discard ca.mount(cb)
discard cb.mount(ca)
let ec = sealErr(stratus(gc).mount(ca))
check(ec.kind == seRouter, "cycle is a router error")
check(ec.router.kind == reCycle, "cycle kind")
check(($ec.router).contains("mount cycle"), "cycle message")
check(($ec.router).contains("->"), "cycle chain")

var gc2 = newGraph()
let selfCycle = group("/self")
discard selfCycle.mount(selfCycle)
let ec2 = sealErr(stratus(gc2).mount(selfCycle))
check(ec2.router.kind == reCycle, "self cycle kind")

# A graph error is reported as seDependency, with the underlying DepError.
var g5 = newGraph()
discard g5.provide(Singleton, "bad", proc (r: Resolver): Result[int, DepError] =
  err[int, DepError](missing("clock", "bad")))
let e5 = sealErr(stratus(g5).mount("/", routes().get("/x", okH)))
check(e5.kind == seDependency, "dependency seal error kind")
check(e5.dependency.kind == Missing, "dependency error kind")
let msg = $e5
check(msg.contains("clock"), "dependency error names the key")

finish()