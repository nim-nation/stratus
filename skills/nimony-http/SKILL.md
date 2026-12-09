---
name: Stratus HTTP
description: Build HTTP backends in Nimony with stratus: App and Router, groups, middleware, typed responses, vessel DI and Inertia pages.
---

# Stratus HTTP

Use stratus when you are writing a Nimony HTTP backend: routes, handlers,
middleware, JSON/problem responses or server-rendered Inertia pages. Stratus is
deliberately not a template engine, ORM or async framework; keep those concerns
in `glyph`/`siphon` and call them from handlers.

## Minimal server

```nim
import std/syncio
import vessel
import stratus/http
import stratus/serve

proc health(x: Exchange) {.passive.} =
  x.respond(text("ok"))

proc main() {.passive, raises.} =
  let g = newGraph()
  let api = group("/api")
    .render(problemJson())
    .get("/health", health)
  let app = stratus(g).mount(api)
  run(app, defaultConfig(8080'u16))

main()
```

Compile from the package root so `nimony.paths` resolves the deps:

```sh
nimony c -d:release -o:bin/server examples/hello/main.nim
./bin/server
```

## Composition

- `group(prefix)` builds a router fragment; `mount` attaches it to the app or
  to another group. Prefixes compose, so `/api` + `/v1` is `/api/v1`.
- `.get`, `.post`, `.put`, `.patch`, `.delete`, `.handle` add routes.
- `.around(middleware)` wraps a subtree; `.before(check)` runs a guard before
  the handler.
- `stratus(g)` (or the app builder) seals the router and reports cycles or
  duplicate routes. Do not bypass `seal`.
- `run(app, config)` starts the `std/httpserver` adapter; `defaultConfig(port)`
  and `cfg.bodyLimit` are the usual knobs.

## Handlers and responses

```nim
proc user(x: Exchange) {.passive.} =
  let id = x.pathInt("id")
  if id <= 0:
    x.fail(invalid("id", "must be positive"))
  else:
    x.respond(json("{\"id\":" & $id & "}"))
```

`x.respond(Response)` answers; `x.fail(Fault)` goes through the configured
`FaultRenderer` (`problemJson()` is the RFC 9457 default). Common constructors:
`text`, `json`, `empty`, `redirect`, `stream`, `withHeader`. Values with an
`intoResponse` overload can be passed directly to `x.respond`.

Use `Path[T](name: "...")` or `x.get(Path[int](...))` for typed path params;
`x.queryParam("q")`, `x.pathParam("id")` and `x.req.peer` cover the rest.

## DI and errors

`vessel` is the dependency injection package: create a `newGraph()`, register
Singletons/Scoped/Transient values and call `seal()` before serving. Handlers
receive the graph through the app/runtime; do not reach for module globals.

Faults are values: `invalid`, `unauthenticated`, `notFound`, `internal` and
friends carry status and detail. The detail stays in the log when the renderer
is a problem renderer; do not leak internals in responses.

## Pages and static assets

A page is a `View`: `x.respond(document("<h1>hi</h1>"))` or
`x.respond(representation(json))`; `withVary`/`withHeader`/`withStatus`
decorate it and `viewFaults` is the error-page seam. folio converts a `Doc`
with `view(d)`, so both adapters end in the same verb (`x.respond(doc)`).

Static files are a value read once at boot:

```nim
let built = assetsIn("ui-dist/assets")      # absent dir = dev (empty)
let app = stratus(newGraph()).mount(staticRouter(built))
```

`assetsOf(dir, ["site.css"])` is the strict, explicit list (a missing file is
an `Err`); `assetsIn` is a built directory, served with `no-cache` + weak
ETag, or `immutable` when the name carries the hash (`nmHashed`). A missing
asset is `problem+json`, never an HTML page. `tryAssets(x, a)` is the
express-style lookup an adapter uses. An SPA adds
`.around(spaFallback(site))`: an unmatched GET/HEAD navigation gets
`index.html`, while chunks, JSON and answered 404s keep their status.
See `examples/static-spa/`.

## Inertia

`stratus/http/inertia` serves Inertia v3 pages (`X-Inertia`, version
409s, partial reloads, shared/once/deferred props). Follow
`examples/inertia/` and read `docs/inertia.md`; the page component is a value,
not a string template.

## Verify

- `ci/check.sh` runs the unit suite and the integration scripts.
- `examples/hello` is the smallest end-to-end server; `examples/http-features`
  tours responses, guards, path params and the manifest.
- Check `docs/http-reference.md` and `docs/composition.md` before inventing a
  new response or middleware shape.

## Pitfalls

- Importing `stratus` pulls in the runtime; a library that only needs the HTTP
  values should import `stratus/http`.
- Forgetting `seal`/`stratus(g)` leaves duplicate routes undetected.
- Do not add `-p:../...` paths or sibling checkouts; `pnak fetch` fills `deps/`
  and `nimony.paths` is the only path source.
- Handlers are `{.passive.}`; do not block the runtime with synchronous I/O in
  a hot path.