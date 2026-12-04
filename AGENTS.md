# stratus — agent notes

- stratus is the HTTP kernel. It knows `vessel` but never SQL or `siphon`.
- HTTP effects are Exchange-first: `x.respond(...)`, `x.respondJson(...)`,
  `x.get(...)`. `x.dep(k)` lives in Breeze but follows the same convention.
- Data transformations are value-first: `q.findOne(User, db)`,
  `r.toFault()`.
- `respond(Result[T, Fault])` and `respondJson(Result[T, Fault])` are the
  result-aware boundary.
- Do not add DB-specific error mapping here; that is Breeze.
- Do not add generic Result combinators; that is tide.
- Nimony 0.6.4 does not support generic UFCS with brackets. Use
  `q.findOne(User, db)`, not `q.findOne[User](db)`.
- Keep `docs/composition.md` and the golden-path tests in sync.
