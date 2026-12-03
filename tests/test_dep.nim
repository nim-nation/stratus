import std/[syncio, assertions]
import std/result
import stratus/dep

{.feature: "assumeSync".}

var checks = 0

proc check(cond: bool; what: string) =
  inc checks
  if not cond:
    raiseAssert("FAIL: " & what)

proc eqInt(r: Result[int, DepError]; v: int): bool =
  case r
  of Ok(x): result = x == v
  of Err(_): result = false

# --- singleton value -------------------------------------------------------
var g = newGraph()
let kPort = g.value(Singleton, "port", 8080)
let r = resolver(g)
check(eqInt(r.get(kPort), 8080), "singleton value")

# --- factory ---------------------------------------------------------------
let kDouble = g.provide(Singleton, "double", proc (r: Resolver): Result[int, DepError] =
  r.get(kPort).map(proc (v: int): int = v * 2))
check(eqInt(r.get(kDouble), 16160), "factory sees dependency")

# --- scoped ----------------------------------------------------------------
let kReq = g.provide(Scoped, "request-id", proc (r: Resolver): Result[int, DepError] =
  ok[int, DepError](7))
let childA = child(r)
let childB = child(r)
check(eqInt(childA.get(kReq), 7), "scoped child A")
check(eqInt(childB.get(kReq), 7), "scoped child B")

# --- transient -------------------------------------------------------------
var counter = 0
let kT = g.provide(Transient, "transient", proc (r: Resolver): Result[int, DepError] =
  inc counter
  ok[int, DepError](counter))
check(eqInt(r.get(kT), 1), "transient first")
check(eqInt(r.get(kT), 2), "transient second")

# --- override --------------------------------------------------------------
g.override(kPort, 9090)
check(eqInt(r.get(kPort), 9090), "override")

# --- missing key (a key from another graph) --------------------------------
var g2 = newGraph()
let kOther = g2.value(Singleton, "other", 1)
case r.get(kOther)
of Ok(_): check(false, "foreign key must be missing")
of Err(e): check(e.kind == Missing, "foreign key reports Missing")

# --- cycle -----------------------------------------------------------------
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
of Err(e): check(e.kind == Cycle, "cycle detected")

# --- seal builds singletons ------------------------------------------------
var gs = newGraph()
var built = 0
let kS = gs.provide(Singleton, "s", proc (r: Resolver): Result[int, DepError] =
  inc built
  ok[int, DepError](5))
case seal(gs)
of Ok(_): check(built == 1, "seal builds singleton")
of Err(e): check(false, "seal failed: " & $e)
check(gs.len == 1, "graph length")

echo "ok: " & $checks & " checks"
