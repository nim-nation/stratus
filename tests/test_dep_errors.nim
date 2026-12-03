import std/[syncio, result]
import stratus/dep
import ./harness

{.feature: "assumeSync".}

# The error text is part of the operator experience.
eqStr($missing("clock", "users"), "missing dependency 'clock' needed by 'users'", "Missing text")
eqStr($cycle(@["a", "b", "a"]), "dependency cycle: a -> b -> a", "Cycle text")
eqStr($failed("boom"), "dependency failed: boom", "Failed text")
eqStr($DepError(kind: Expired), "dependency expired", "Expired text")

var g = newGraph()
let k = g.value(Singleton, "k", 1)
let r = resolver(g)
try:
  eqInt(r.need(k), 1, "need on Ok")
except:
  check(false, "need on Ok raised")

# need() on a foreign key raises a BugError, not a Result.
var g2 = newGraph()
let kOther = g2.value(Singleton, "other", 1)
var raised = false
try:
  discard r.need(kOther)
except:
  raised = true
check(raised, "need raises on Missing")

# A cycle reports the path, including the closing name.
type Keys = ref object
  a: Key[int]
  b: Key[int]
var gc = newGraph()
let ks = Keys()
ks.a = gc.provide(Singleton, "a", proc (r: Resolver): Result[int, DepError] =
  r.get(ks.b))
ks.b = gc.provide(Singleton, "b", proc (r: Resolver): Result[int, DepError] =
  r.get(ks.a))
case seal(gc)
of Ok(_): check(false, "cycle must fail seal")
of Err(e):
  check(e.kind == Cycle, "cycle kind")
  eqInt(e.path.len, 3, "cycle path length")
  eqStr(e.path[0], "a", "cycle path starts at a")
  eqStr(e.path[2], "a", "cycle path closes at a")

# A factory's error is propagated unchanged.
var gf = newGraph()
let kF = gf.provide(Singleton, "f", proc (r: Resolver): Result[int, DepError] =
  err[int, DepError](failed("no database")))
case seal(gf)
of Ok(_): check(false, "failed factory must fail seal")
of Err(e):
  check(e.kind == Failed, "failed kind")
  eqStr(e.detail, "no database", "failed detail")

finish()
