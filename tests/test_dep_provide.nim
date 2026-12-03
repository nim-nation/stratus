import std/[syncio, result]
import stratus/dep
import ./harness

{.feature: "assumeSync".}

var g = newGraph()
let kA = g.value(Singleton, "a", 1)
let kB = g.provide(Scoped, "b", proc (r: Resolver): Result[int, DepError] =
  ok[int, DepError](2))

eqInt(g.len, 2, "graph length")
eqStr(g.nameOf(0), "a", "name of provider 0")
eqStr(g.nameOf(1), "b", "name of provider 1")
check(g.lifeOf(0) == Singleton, "life of provider 0")
check(g.lifeOf(1) == Scoped, "life of provider 1")

let r = resolver(g)
eqInt(r.get(kA).get(-1), 1, "value resolves")
eqInt(r.get(kB).get(-1), 2, "factory resolves")

# A key from another graph must not alias by index.
var g2 = newGraph()
let kOther = g2.value(Singleton, "other", 99)
case r.get(kOther)
of Ok(_): check(false, "foreign key must be Missing")
of Err(e): check(e.kind == Missing, "foreign key reports Missing")

# map keeps the error channel.
eqInt(r.get(kA).map(proc (v: int): int = v + 1).get(-1), 2, "map on Ok")
case r.get(kOther).map(proc (v: int): int = v)
of Ok(_): check(false, "map on Err must stay Err")
of Err(e): check(e.kind == Missing, "map preserves Err")

# A key is only obtainable from provide/value; the index is not exposed.
let kC = g.value(Transient, "c", 3)
eqInt(r.get(kC).get(-1), 3, "transient value")

finish()
