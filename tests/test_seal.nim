import std/[syncio, assertions]
import std/result
import stratus/dep

{.feature: "assumeSync".}

var checks = 0
proc check(cond: bool; what: string) =
  inc checks
  if not cond: raiseAssert("FAIL: " & what)

# A singleton that asks for a scoped value is a wiring error: seal must
# reject it instead of silently promoting the scoped value to a singleton.
var g = newGraph()
let kScoped = g.provide(Scoped, "request", proc (r: Resolver): Result[int, DepError] =
  ok[int, DepError](1))
let kSingle = g.provide(Singleton, "service", proc (r: Resolver): Result[int, DepError] =
  r.get(kScoped))
case seal(g)
of Ok(_): check(false, "scoped-in-singleton must fail seal")
of Err(e): check(e.kind == Failed, "scoped-in-singleton is Failed")

# A factory that reports Missing fails seal, not the first request.
var g2 = newGraph()
let kBad = g2.provide(Singleton, "bad", proc (r: Resolver): Result[int, DepError] =
  err[int, DepError](missing("clock", "bad")))
case seal(g2)
of Ok(_): check(false, "missing must fail seal")
of Err(e): check(e.kind == Missing, "missing is Missing")

# seal is idempotent: a second call does not rebuild singletons.
var g3 = newGraph()
var built = 0
let kOk = g3.provide(Singleton, "ok", proc (r: Resolver): Result[int, DepError] =
  inc built
  ok[int, DepError](1))
discard seal(g3)
discard seal(g3)
check(built == 1, "seal builds a singleton once")

echo "ok: " & $checks & " checks"
