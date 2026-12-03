import std/[syncio, result]
import stratus/dep
import ./harness

{.feature: "assumeSync".}

# seal builds singletons and is idempotent.
var g = newGraph()
var built = 0
let kOk = g.provide(Singleton, "ok", proc (r: Resolver): Result[int, DepError] =
  inc built
  ok[int, DepError](1))
case seal(g)
of Ok(_): check(built == 1, "seal builds the singleton")
of Err(e): check(false, "seal failed: " & $e)
case seal(g)
of Ok(_): check(built == 1, "seal does not rebuild")
of Err(e): check(false, "second seal failed: " & $e)

# seal returns the same graph, so it composes with the resolver.
var g2 = newGraph()
let k = g2.value(Singleton, "k", 7)
case seal(g2)
of Ok(sealed): eqInt(resolver(sealed).get(k).get(-1), 7, "sealed graph resolves")
of Err(e): check(false, "seal failed: " & $e)

# A singleton that asks for a scoped value is a wiring error.
var g3 = newGraph()
let kScoped = g3.provide(Scoped, "request", proc (r: Resolver): Result[int, DepError] =
  ok[int, DepError](1))
let kBad = g3.provide(Singleton, "service", proc (r: Resolver): Result[int, DepError] =
  r.get(kScoped))
case seal(g3)
of Ok(_): check(false, "scoped-in-singleton must fail")
of Err(e): check(e.kind == Failed, "scoped-in-singleton is Failed")

# A missing dependency is reported at seal, not at the first request.
var g4 = newGraph()
let kMissing = g4.provide(Singleton, "bad", proc (r: Resolver): Result[int, DepError] =
  err[int, DepError](missing("clock", "bad")))
case seal(g4)
of Ok(_): check(false, "missing must fail seal")
of Err(e): check(e.kind == Missing, "missing is Missing")

finish()
