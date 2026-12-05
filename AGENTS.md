# stratus — agent notes

- stratus is the HTTP kernel. It knows `vessel` but never SQL or `siphon`.
- HTTP effects are Exchange-first: `x.respond(...)`, `x.respondJson(...)`,
  `x.get(...)`. `x.resolve(k)` lives in Breeze but follows the same convention.
- Data transformations are value-first: `q.findOne(User, db)`,
  `r.toFault()`.
- `respond(Result[T, Fault])` and `respondJson(Result[T, Fault])` are the
  result-aware boundary.
- Do not add DB-specific error mapping here; that is Breeze.
- Do not add generic Result combinators; that is tide.
- Middleware is a pure factory: `func name(...): Middleware`, returning a
  `{.passive, closure.}` Handler. Never mark the factory `.passive`; it runs
  in `seal()`. Post-processors take `var Response` (Response is move-only).
- Route-level middleware is `routes().get("/x").around(mw).handle(h)`; do not
  reintroduce the `mount("/", ...)` workaround.
- Nimony 0.6.5 does not support generic UFCS with brackets. Use
  `q.findOne(User, db)`, not `q.findOne[User](db)`.
- After a large change (router, runtime, middleware, response path), run the
  benchmarks: `ONLY=stratus RUNS=5 ./benchmarks/run.sh`. Compare req/s and
  p99 against the previous run; a regression outside run noise (~±3%) blocks
  the change. Restore `benchmarks/results*.tsv` afterwards unless the run is
  meant to update the published table.
- Keep `docs/composition.md` and the golden-path tests in sync.
