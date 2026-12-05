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
- Docs, examples and the guide lead with `group(prefix)`. The inline
  `mount("/prefix", routes()...)` form is the low-level fallback for a
  throwaway subtree; `mount("/", ...)` is never the idiom.
- Nimony 0.6.5 does not support generic UFCS with brackets. Use
  `q.findOne(User, db)`, not `q.findOne[User](db)`.
- A group is a `Router` with a relative `prefix`. Do not add a second
  `Group` type. `group(p)` builds; `mount` attaches. Prefixes compose in
  `seal()`; `dispatch` and the trie do not know about groups.
- Group/mount prefixes are static. A `:param` in a prefix is a seal error
  (`reParamInPrefix`); put it in the route pattern instead. The 404 fallback
  matches prefixes as strings, not through the trie.
- A child group inherits its parent's middleware **and** renderer unless it
  set its own. Keep `rendererSet` accurate: the Inertia bridge relies on it.
- Mount cycles are a seal error (`reCycle`), never recursion. Keep the
  stack in `flatten` when touching the mount walk.
- Duplicate route validation compares **shape**, not just the pattern string:
  `/u/:id` and `/u/:userId` collide because the trie has one `:param` child
  per node.
- After a router/runtime change, run a labeled pre/post benchmark:
  `LABEL=pre-groups ONLY=stratus ENDPOINTS="text users mw big" RUNS=5 ./benchmarks/run.sh`,
  then the same with `LABEL=post-groups`, and compare with
  `./benchmarks/compare.sh <pre.tsv> <post.tsv>`. Commit the baseline and
  post entries in `benchmarks/history/`; restore `benchmarks/results*.tsv`
  unless the run updates the published table. A regression outside run noise
  (~±3%) blocks the change. See `benchmarks/history/README.md`.
- Keep `docs/composition.md`, `docs/http-reference.md` and the golden-path
  tests in sync.
- Every documentation snippet lives in a compiled example or a test. If a
  snippet is only in Markdown, it rots; add it to `examples/` (preferred) or a
  test before calling it documented.
- `Body.limit` is reserved and not enforced; the effective limit is
  `Config.bodyLimit` in `stratus/serve`. Do not document it as working until a
  Result-returning extractor exists.

## Inertia (stratus/http/inertia)

- The server half of the Inertia v3 protocol. It speaks HTTP and JSON only;
  it never learns SQL, sessions or the client. `drift` renders the page.
- JSON construction is `jot` (`JsonBuilder`, `%*`). `stratus/http` does not
  re-export `jot`: that would put jot's `json"..."` literal next to stratus's
  `json(...)` response helper in every importer.
- Props store a writer, never a value: a deferred prop's writer does not run
  unless a partial reload asks for it.
- The value-first prop builders (`put`, `merge`, ...) are templates on
  purpose. Nimony 0.6.5 cannot resolve the generic encoder for a `T` inside a
  closure, but a template expands where the type is concrete. Do not "simplify"
  them into generic procs.
- Named arguments in calls use `=`, not `:` (`inertia(version = "1")`).
  With `:` Nimony parses an object construction.
- Build the `App` at module level when a middleware captures a value. A local
  App inside a `{.passive, raises.}` proc miscompiles the middleware seq to C
  in 0.6.5. The examples do this.
- Mount `inertiaMiddleware` on the app, not on `mount("/", ...)` or a root
  group: an unmatched path runs the app root's fallback chain, not the root
  mount/group's.
- The middleware binds the adapter into the request scope
  (`x.scope.bindLocal(kInertia, ia)`). Handlers call `x.respondPage(p)` and
  never receive the adapter; `respondPage(x, ia, p)` is the pure core. Do not
  put the adapter at module scope just so handlers can see it.
- Add `inertiaMiddleware` first (outermost) so a `before` filter that answers
  a page also sees the binding.
- The HTML shell is a `RootTemplate` proc. The static-SSR template engine
  plugs in there; keep `RootContext` stable.
- The toolchain must carry `std/json`'s `export nifcore` and public
  `readError` (jot needs them). Use a nimony-src checkout until it lands.
- Error pages are implemented: a fault under `inertiaMiddleware` becomes the
  adapter's `errorComponent` (default `"Error"`) with the real status and
  `X-Inertia: true`; a full navigation gets the same page as HTML.
  `inertiaFaults(ia)` is the renderer, built once in the middleware factory.
  Do not paper over a bad response with client-side `onHttpException`
  suppression. Contract and limits: `docs/inertia-error-handling.md`.
- The fault bridge only replaces the default renderer: `Router.render` sets
  `rendererSet`, and `inertiaMiddleware` checks `x.rendererSet`. A mounted
  API subtree keeps its `problemJson`; do not remove the flag to "simplify".
- A `FaultRenderer` receives the `Exchange` (`fn(x, f)`) and lives in
  `exchange.nim`. Do not capture `x` in a renderer stored on `x`: that is a
  reference cycle, and the default `atomicArc` does not collect it.
  `ci/check_kernel_independence.sh` keeps the kernel compilable without jot or
  Inertia.
- Nimony 0.6.5 cannot produce a stack trace on the C backend, and
  `std/stacktraces` only walks amd64 on the native backend. Panics (bounds
  checks, asserts) are fatal and cannot become a 500 page. Never put a trace
  or `$e` in a 500 response: the Inertia page and the default
  `problemJson`/`faultText` renderers omit `detail` for `Internal`.
  `detailOf(internal(...))` is for logs/tests only. Request IDs and structured
  logging are still pending; see `docs/inertia-error-handling.md`
  ("Diagnostics").
- `hello` resolves `"Error"` to a layout-less component
  (`ui/src/views/hello-error.tsx`) because `Layout` links to routes that
  minimal server does not mount. `app` and `styled` use
  `ui/src/pages/Error.tsx` with `Layout`. Keep every entry able to resolve
  its `errorComponent`.
- `examples/inertia/demo.nim` is the shared route surface for `app` and
  `styled`. `hello` has its own minimal entry (`ui/src/views/hello.tsx`).
  Keep the routes and the UI links in sync.
- Keep `docs/inertia.md` and `tests/test_inertia_*` in sync with the API.
