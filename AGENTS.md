# stratus — agent notes

- stratus is the HTTP kernel. It knows `vessel` and the `glyph` leaf (for
  request ids) but never SQL or `siphon`.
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
- After a router/runtime change, run a labeled pre/post benchmark and compare
  before/after; a regression outside run noise (~±3%) blocks the change.
  Procedure, labels and history live in `benchmarks/README.md` and
  `benchmarks/history/README.md`.
- Pool/ioring sizing and the accept loop are measurement-gated, not tuned by
  guesswork. `std/ioring` starts the pool at import (`cores - 1` workers; lanes
  `workerCount + 1`) and `initPool` is otherwise a no-op. The applied startup
  workaround in `run` (`src/stratus/serve.nim`) is: when the requested
  `cfg.poolSize` differs from the import-time `workerCount`, restart it before
  accepting (`shutdownPool(); initPool(cfg.poolSize)`); the accept loop stays on
  the main thread and each connection is dispatched with
  `submit(delay(serveConn(...)), -1)` (lane `-1`, work stealing; round-robin
  measured slower). That restart makes `cfg.poolSize` apply for the normal /
  many-core case; it is not the verified 1-vCPU fix. On a 1-vCPU host the default
  (`poolSize = 2`) grows past the import-time lanes and the committed measurements
  record a startup `AssertionDefect` (`benchmarks/README.md` section "1 core" and
  `docs/enhancements/one-core.md`); the measured efficient shape is `poolSize=1`
  with the accept loop inside the pool and the main thread parked (~1.00 core,
  71–75k req/s), while the current main-thread accept loop with `pool=1` uses
  ~2 cores. Roadmap P0/P1 track the fix. Do not change pool sizing or move the
  accept loop without re-reading `one-core.md`, `scheduling.md` and
  `benchmarks/README.md`, running the labeled benchmark, and verifying on real
  1-core hardware.
- Keep `docs/composition.md`, `docs/http-reference.md` and the golden-path
  tests in sync.
- Every documentation snippet lives in a compiled example or a test. If a
  snippet is only in Markdown, it rots; add it to `examples/` (preferred) or a
  test before calling it documented.
- `Body.limit` is reserved and not enforced; the effective limit is
  `Config.bodyLimit` in `stratus/serve`. Do not document it as working until a
  Result-returning extractor exists.
- `Headers.getAll` / `x.headerAll` exist for repeated `Cookie` and
  `Set-Cookie`. `get` still answers the first value.
- `respond` merges headers already staged on `x.pending`; cookies set before
  the terminal response survive. The pending body is replaced.
- `serve.nim` populates `Request.peer` from the connection. Behind a proxy,
  the app must read `X-Forwarded-For` explicitly.
- Request ids live in `stratus/http/requestid` (`requestIdMiddleware`),
  built on the leaf `glyph` (v7). It preserves a valid incoming UUID, binds
  the id in the request scope (`requestId(x)`) and echoes the header on the
  answered response, including 404s and rendered 500s. The generator is a
  thread-local `V7Generator`; do not turn it into a shared mutable global.
- `anchor` (cookies) and `helm` (sessions) are separate packages. The kernel
  must never import them (checked by `check_kernel_independence.sh`);
  `breeze/session_store` is the SQLite adapter.

## Assets and views

- The asset value lives in `stratus/assets` (std only:
  `ci/check_kernel_independence.sh` compiles it with just `src`). Serving is
  `stratus/http/assets`. The split exists so `folio/site` stays std-only plus
  this module: `folio/ci/check_layering.sh` allows exactly `stratus/assets`
  and still forbids `stratus/http`.
- `assetsOf` is an explicit list: a missing file is a `Result` Err.
  `assetsIn` is a built directory: absent = empty (dev mode). Never scan per
  request: it is read once at boot.
- Naming is policy, not HTTP: `nmHashed` (folio) gives `immutable`;
  `nmVerbatim` (Vite) gives `no-cache` + ETag. The policy lives per file in
  `Asset.cache`.
- The ETag is weak (`W/"sha256"`): `Config.compression` may re-encode the
  body and a strong validator would lie. `304` keeps ETag and Cache-Control.
- `staticRouter` is a mountable group with one GET per file; it mounts its
  own `problemJson()` so a missing asset is never rendered as a page. An
  undeclared path falls to the group's 404. Mount it directly
  (`.mount(staticRouter(a))`), never with an explicit prefix.
- An asset name is route-safe (`[A-Za-z0-9._-]`, no `..`): `assetsOf` fails
  on an invalid name and `assetsIn` skips what does not match, same as
  dotfiles. There is no URL-encoding in the module.
- `tryAssets(x, a)` is the express form for an adapter: if the path is under
  the prefix it answers the file (or a `problem+json` 404) and returns true;
  otherwise it returns false and the request continues.
- HEAD: without an exact HEAD route the router re-matches as GET. The runtime
  suppresses the body and computes `Content-Length`. A page HEAD **runs** the
  handler (flash and deferred included): that is what HTTP asks for.
- A page is a `View` (`document`/`representation`); `x.respond(view)` is the
  single terminal for folio and Inertia. `intoResponse` sets Content-Type,
  `Vary` (deduped) and `nosniff`; it carries no cache/ETag.
- `viewFaults(proc (x, f): View)` is the error-page seam; folio and
  `inertiaFaults` use it.
- `Inertia.ui` is the build the adapter serves itself
  (`inertia(ui = "...")`), and the CSS it serves is linked only by
  `defaultRoot` (a custom `withRoot` must iterate `ctx.styles`). Inertia's
  assets are not routes: they do not appear in the manifest and `/assets/`
  is reserved while `ui` has files. The middleware answers assets before
  `next`: auth mounted inside does not see them.
- SPA: `spaFallback(a)` rewrites an **unmatched** GET/HEAD 404 with
  `Accept: text/html` to the index. A route's 404 (the router sets
  `x.matched`), a JSON call or a chunk under `skip` ("/assets/") keep their
  status; both the rewritten 200 and the remaining 404 carry
  `Vary: Accept`. The pending review is a replaceable 404 terminal
  (roadmap P1).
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
  (`x.scope.bindLocal(kInertia, ia)`). Handlers call `x.respond(page)` and
  never receive the adapter; `respondPage` is the alias and
  `respondPage(x, ia, p)` the pure core. Do not put the adapter at module
  scope just so handlers can see it.
- Add `inertiaMiddleware` early so a `before` filter that answers a page also
  sees the binding. With helm, `withSessions` goes before it (outermost) so
  the flash/error providers can read the session.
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
  `detailOf(internal(...))` is for logs/tests only. Request ids are provided
  by `requestIdMiddleware`; structured logging and trace plumbing are still
  pending. See `docs/inertia-error-handling.md` ("Diagnostics").
- `hello` resolves `"Error"` to a layout-less component
  (`ui/src/views/hello-error.tsx`) because `Layout` links to routes that
  minimal server does not mount. `app` and `styled` use
  `ui/src/pages/Error.tsx` with `Layout`. Keep every entry able to resolve
  its `errorComponent`.
- `examples/inertia/demo.nim` is the shared route surface for `app` and
  `styled`. `hello` has its own minimal entry (`ui/src/views/hello.tsx`).
  Keep the routes and the UI links in sync.
- Protocol parity that is easy to regress:
  - Shared props are normal props on a partial reload: only the requested one
    travels. `sharedAlways` is the opt-in exception. The page object always
    carries the `sharedProps` name list.
  - `always` survives both `only` and `except`, like AlwaysProp in the other
    adapters.
  - A once prop keeps its `onceProps` metadata when the client skips it; `key`
    and `fresh` are supported, and an explicit partial request still returns
    it.
  - Merge/once metadata is announced for deferred/optional props excluded
    from a full load. `X-Inertia-Reset` suppresses merge metadata;
    `X-Inertia-Infinite-Scroll-Merge-Intent: prepend` moves a merge to
    `prependProps`.
  - `always` is not the only always-included prop: `errors` is written on
    every response, including partials.
  - `X-Inertia-Error-Bag` nests the default bag under the requested name.
  - The middleware normalizes redirects: 301/302 after PUT/PATCH/DELETE/QUERY
    becomes 303, an external Location becomes 409 + `X-Inertia-Location`, a
    fragment Location becomes 409 + `X-Inertia-Redirect`, and an empty 200
    redirects back to the referer.
  - The stale-version response carries `X-Inertia-Version`.
  - Page history flags: `clearHistory`, `encryptHistory`, `preserveFragment`,
    `preserveBigIntegers`. Big integers are emitted as `{"$bigint":"..."}`.
  - Dot-notation props are nested before serialization; partial filters and
    metadata paths use the same dot paths.
  - `scrollProps` and `liveProps` are page metadata. The server builds them
    without importing pulse; `pulse/inertia` publishes envelopes and
    `pulse/stratus` owns the socket.
  - Sessions enter through the `flashProvider`, `errorsProvider` and
    `historyProvider` seams. `helm/inertia` fills them; the kernel never
    imports helm.
- Keep `docs/inertia.md`, `docs/inertia-error-handling.md`,
  `examples/inertia/*` and `tests/test_inertia_*` in sync with the API.
- `/labs` (client helpers) and `/labs/props` (optional/deferred) are split on
  purpose: core re-requests every `deferredProps` entry on each visit, so a
  polled page that declares one costs two requests per tick. Do not merge them
  back; `docs/inertia.md` ("Deferred se vuelve a diferir") documents the
  escape hatch (`only: ['message', 'stats']` in the poll).
- Examples read config from the process environment only (`std/envvars`
  local helpers; no `.env` loading, no `loam`). The kernel must not import
  `loam`: it is not in `stratus.nimk` (nor the rendered `.nimble`), and `check_kernel_independence.sh`
  rejects it. Full-stack demos that need pulse/helm do not live here; they
  belong to the `nim-nation/examples` repo.
- Nimony resolves the exported routines attached to an argument's nominal
  type without an import (`doc/language.md`, "Routines attached to argument
  types"). It is the spec, not a compiler bug; do not "fix" it.
