import std/[syncio, result]
import stratus/dep
import ./harness

{.feature: "assumeSync".}

var g = newGraph()
let r = resolver(g)

# Singleton: one per graph, shared by every child.
var singletonBuilt = 0
let kS = g.provide(Singleton, "singleton", proc (r: Resolver): Result[int, DepError] =
  inc singletonBuilt
  ok[int, DepError](10))
let c1 = child(r)
let c2 = child(r)
eqInt(c1.get(kS).get(-1), 10, "singleton from child 1")
eqInt(c2.get(kS).get(-1), 10, "singleton from child 2")
eqInt(singletonBuilt, 1, "singleton built once")

# Scoped: one per child scope, cached inside it.
var scopedBuilt = 0
let kSc = g.provide(Scoped, "scoped", proc (r: Resolver): Result[int, DepError] =
  inc scopedBuilt
  ok[int, DepError](scopedBuilt))
let a = child(r)
let b = child(r)
eqInt(a.get(kSc).get(-1), 1, "scoped child A first")
eqInt(b.get(kSc).get(-1), 2, "scoped child B first")
eqInt(a.get(kSc).get(-1), 1, "scoped child A cached")
eqInt(b.get(kSc).get(-1), 2, "scoped child B cached")
eqInt(scopedBuilt, 2, "scoped built per child")

# Transient: a fresh value on every resolution.
var transientBuilt = 0
let kT = g.provide(Transient, "transient", proc (r: Resolver): Result[int, DepError] =
  inc transientBuilt
  ok[int, DepError](transientBuilt))
eqInt(r.get(kT).get(-1), 1, "transient first")
eqInt(r.get(kT).get(-1), 2, "transient second")
eqInt(transientBuilt, 2, "transient built every time")

# Override writes the root and is visible to existing resolvers.
let kO = g.value(Singleton, "overridable", 100)
eqInt(r.get(kO).get(-1), 100, "before override")
g.override(kO, 200)
eqInt(r.get(kO).get(-1), 200, "after override")
eqInt(c1.get(kO).get(-1), 200, "override visible to child")

# A child still sees the singleton built in the root.
eqInt(c1.get(kS).get(-1), 10, "child sees singleton")

finish()
