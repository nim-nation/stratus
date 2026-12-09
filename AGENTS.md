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
- After a router/runtime change, run a labeled pre/post benchmark:
  `LABEL=pre-groups ONLY=stratus ENDPOINTS="text users mw big" RUNS=5 ./benchmarks/run.sh`,
  then the same with `LABEL=post-groups`, and compare with
  `./benchmarks/compare.sh <pre.tsv> <post.tsv>`. Commit the baseline and
  post entries in `benchmarks/history/`; restore `benchmarks/results*.tsv`
  unless the run updates the published table. A regression outside run noise
  (~±3%) blocks the change. See `benchmarks/history/README.md`.
- `std/ioring` sizes its lanes (`workerCount + 1`) when it is imported.
  Never grow the pool after that: `run` must clamp `cfg.poolSize` to the
  import-time `workerCount`. The current default
  `max(2, min(4, cores div 2))` is 2 on a 1-core host, which grows the pool
  past the lanes and crashes at startup (same path as growing 13→14 on a
  14-core host). See `docs/enhancements/one-core.md`.
- For a 1-core deployment the accept loop belongs inside the pool and the
  main thread parks. `poolSize=1` with the old main-thread accept loop is
  two threads (the passive-wait hook steals work) and loses ~30% per core.
  Do not move the accept loop back without a measurement.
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

## Assets y vistas

- El valor de assets es `stratus/assets` (solo std:
  `ci/check_kernel_independence.sh` lo compila con solo `src`). El serving es
  `stratus/http/assets`. El corte existe para que `folio/site` sea std-only +
  este módulo: `folio/ci/check_layering.sh` permite exactamente
  `stratus/assets` y sigue prohibiendo `stratus/http`.
- `assetsOf` es una lista explícita: archivo faltante = `Result` Err.
  `assetsIn` es un directorio construido: ausente = vacío (el modo dev).
  Nunca se escanea por request: se lee una vez al boot.
- El naming es política, no HTTP: `nmHashed` (folio) da `immutable`;
  `nmVerbatim` (Vite) da `no-cache` + ETag. La política vive por archivo en
  `Asset.cache`.
- El ETag es débil (`W/"sha256"`): `Config.compression` puede recodificar el
  body y un validador fuerte mentiría. El `304` conserva ETag y Cache-Control.
- `staticRouter` es un grupo montable con una GET por archivo; monta su
  propio `problemJson()` para que un asset faltante no se renderice como
  página. Un path no declarado cae al 404 del grupo. Montalo directo
  (`.mount(staticRouter(a))`), nunca con un prefijo explícito.
- Un nombre de asset es route-safe (`[A-Za-z0-9._-]`, sin `..`): `assetsOf`
  falla con un nombre inválido y `assetsIn` omite lo que no cumple, igual
  que los dotfiles. No hay URL-encoding en el módulo.
- `tryAssets(x, a)` es la forma express para un adapter: si el path cae bajo
  el prefijo, responde el archivo (o un `problem+json` 404) y devuelve true;
  si no, devuelve false y la request sigue.
- HEAD: si no hay una ruta HEAD exacta, el router re-matchea como GET. El
  runtime suprime el body y calcula `Content-Length`. Un HEAD de página
  **ejecuta** el handler (flash y deferred incluidos): es lo que HTTP pide.
- Una página es un `View` (`document`/`representation`); `x.respond(view)` es
  el terminal único de folio e Inertia. `intoResponse` fija Content-Type,
  `Vary` (deduplicado) y `nosniff`; no lleva cache/ETag.
- `viewFaults(proc (x, f): View)` es el seam de páginas de error; folio y
  `inertiaFaults` lo usan.
- `Inertia.ui` es el build que el adapter sirve él mismo
  (`inertia(ui = "...")`), y el CSS que sirve se linkea solo desde
  `defaultRoot` (un `withRoot` propio debe iterar `ctx.styles`). Los assets
  de Inertia no son rutas: no aparecen en el manifest y `/assets/` queda
  reservado mientras `ui` tenga archivos. El middleware responde los assets
  antes de `next`: el auth montado dentro no los ve.
- SPA: `spaFallback(a)` reescribe un 404 **no matcheado** de GET/HEAD con
  `Accept: text/html` por el índice. Un 404 de una ruta (el router setea
  `x.matched`), un JSON o un chunk bajo `skip` ("/assets/") conservan su
  status; el 404 y el 200 reescrito llevan `Vary: Accept`. La revisión
  pendiente es un terminal de 404 reemplazable (roadmap P1).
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
  `loam`: it is not in `stratus.nimble`, and `check_kernel_independence.sh`
  rejects it. Full-stack demos that need pulse/helm do not live here; they
  belong to the `nim-nation/examples` repo.
- Nimony resolves the exported routines attached to an argument's nominal
  type without an import (`doc/language.md`, "Routines attached to argument
  types"). It is the spec, not a compiler bug; do not "fix" it.
