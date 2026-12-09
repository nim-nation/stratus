# Inertia error pages: server contract and design

**Status:** error pages are implemented (`stratus/http/inertia`). Request ids
are implemented as `requestIdMiddleware` (`stratus/http/requestid`). Structured
500 logging and trace plumbing are designed here but not implemented yet. The
toolchain findings in "What Nimony 0.6.5 can and cannot catch" are load-bearing:
read them before changing the 500 path.

## What a fault looks like now

A 404 under `inertiaMiddleware` is the app's `Error` component, not
`application/problem+json`:

```sh
curl -i -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  localhost:8080/users/99
```

```http
HTTP/1.1 404 Not Found
Content-Type: application/json; charset=utf-8
X-Inertia: true
Vary: X-Inertia
```

```json
{
  "component": "Error",
  "props": {
    "status": 404,
    "message": "Not Found",
    "detail": "user 99",
    "app": "Nimony × drift",
    "auth": { "user": "Ada", "role": "admin" },
    "errors": {}
  },
  "url": "/users/99",
  "version": "1"
}
```

A full-page navigation to a typo URL answers the same page with the real
status and the app's HTML shell:

```sh
curl -i localhost:8080/nope        # 404 text/html, Error embedded
```

A 500 keeps the status and the page but drops the detail:

```sh
curl -i -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' localhost:8080/boom
# 500, X-Inertia: true, component Error, message Internal Server Error,
# no "detail" prop
```

The same rule applies outside Inertia: `problemJson()` and `faultText()` omit
the `detail` field for an `Internal` fault, so an API subtree never echoes
`$e` or the string passed to `internal(...)`. `detailOf(internal(...))`
remains the raw value for logs and tests.

## The contract

Inertia's client decides how to process a response with one check:

```ts
isInertiaResponse() {
  return this.hasHeader('x-inertia')
}
```

If the header is present, the body is a page object and the status may be
`>= 400`; core fires `onHttpException` and then renders the page. If the
header is absent, core falls back to `handleNonInertiaResponse` and shows its
diagnostic modal (`#inertia-error-dialog`).

Therefore: **under an Inertia subtree, a fault that should be visible to the
user becomes an Inertia page with the original status and `X-Inertia: true`.**
`problemJson` remains right for API subtrees that do not mount the error
bridge.

## Target behavior

| Request | Route/status | Response |
|---|---|---|
| Inertia visit (`X-Inertia: true`) | 404 missing route | 404, `X-Inertia: true`, page `Error` with `status` + `detail` |
| Inertia visit | 404 from `x.fail(notFound(...))` | same |
| Inertia visit | explicit 500 (`x.fail(internal(...))`) | 500, `X-Inertia: true`, page `Error` without `detail` |
| Inertia visit | 403/401/422 fault | same, with the real status and `detail` |
| Inertia visit | 409 stale version | unchanged: 409 + `X-Inertia-Location`, no error page |
| Inertia visit | 413 body too large | unchanged: `problem+json`; dispatch never ran |
| Full page navigation | 404/500 | 404/500 HTML shell with the same `Error` page embedded |
| API subtree with an explicit `.render(...)` | any fault | unchanged; the bridge does not overwrite a mounted renderer |
| Successful visit | 200/303 | unchanged |

## Implementation

### Page responses carry a status

`src/stratus/http/inertia/page.nim` has `pageView(ia, x, p, status)` as a
`View`, and both `respond`/`respondPage` overloads take `status = 200`. The
status is preserved for the JSON and the HTML representation:

```nim
proc pageView*(ia: Inertia; x: Exchange; p: Page; status = 200): View =
  let info = requestInfo(x)
  let body = pageJson(ia, x, p, info)
  if info.isInertia:
    result = representation(body, status = status)
      .withHeader("X-Inertia", "true")
      .withVary("X-Inertia")
  else:
    result = document(shellHtml(ia, x, p, body), status)
      .withVary("X-Inertia")
```

`pageResponse(ia, x, p, status)` is exactly
`pageView(...).intoResponse()`, for callers that already hold the adapter.
The fault renderer builds a `View` through `viewFaults` (the same seam folio
uses); it does not replace an answered response. All of this lives in
Inertia, not in the kernel: the kernel does not know what a page is.

### The adapter names its error component

`Inertia.errorComponent` defaults to `"Error"`. An empty name disables the
bridge and leaves the subtree's renderer in charge. `withErrorPage(ia, name)`
swaps it, like `withRoot` swaps the shell.

Every entry that mounts the middleware must resolve that component. `app` and
`styled` share `ui/src/pages/Error.tsx` (with `Layout`). `hello` resolves the
same component name to `ui/src/views/hello-error.tsx`, which has no Layout:
the shared layout links to `/users` and `/subscribe`, routes the minimal
server does not mount. Do not disable the bridge there unless you accept the
diagnostic modal on a typo URL.

### The fault renderer is built once, at seal

`inertiaFaults(ia)` lives in `src/stratus/http/inertia/faults.nim`. It
renders `status`, `message` (`titleOf(f)`) and, for statuses below 500,
`detail`. A 500 never carries the fault's detail.

The middleware creates the renderer **once in the factory**, not per request:

```nim
func inertiaMiddleware*(ia: Inertia): Middleware =
  let version = ia.version
  let bridge = ia.errorComponent.len > 0
  var faults = problemJson()
  if bridge:
    faults = inertiaFaults(ia)
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      ...
      if bridge and not x.rendererSet:
        x.renderer = faults
      next(x)
```

The handler is `{.passive.}`; the renderer is created outside it, so Nimony
0.6.5's closure lowering inside passive procs is not involved.

### The renderer receives the Exchange

`FaultRenderer` moved from `types.nim` to `exchange.nim` and its function now
takes the request:

```nim
type FaultRenderer* = ref object
  fn: proc (x: Exchange; f: Fault): Response {.closure.}

proc render*(r: FaultRenderer; x: Exchange; f: Fault): Response
```

This is a kernel seam, not an Inertia feature: a renderer may depend on
`Accept`, locale, tenant or a request id. `problemJson` and `faultText` ignore
`x`; they are `func`s and need no request. `x.fail(f)` calls
`x.renderer.render(x, f)` and falls back to a plain `Internal Server Error`
if the renderer itself raises a catchable error, so a broken renderer
cannot drop the connection.

**Why not capture `x` in the renderer closure?** That creates the cycle
`Exchange → FaultRenderer → closure env → Exchange`. The default memory
management is `atomicArc` (no cycle collector; `std/ioring` refuses
`arc`/`orc`, and `yrc` is opt-in), so the cycle leaks one `Exchange` — with
its body and headers — per request, not only on errors. Passing `x` as a
parameter avoids the cycle without changing the renderer's capabilities.

The kernel independence is enforced by `ci/check_kernel_independence.sh`: a
program importing `stratus/http/{types,exchange,router}` compiles with only
`src` + `vessel`, no jot and no Inertia. No kernel module imports Inertia.

### `rendererSet`: a bridge does not overwrite a mounted renderer

`Router`, `Route`, the per-prefix fallbacks and the `Exchange` carry
`rendererSet`. `routes()` starts it false; `.render(f)` sets it true;
`flatten` propagates the effective renderer **and** `rendererSet` to child
groups; `dispatch` copies them for the matched route or the 404 fallback. The
error bridge only replaces the default renderer:

```nim
if bridge and not x.rendererSet:
  x.renderer = faults
```

That is what lets an API subtree mounted under the Inertia router keep
`problemJson`:

```nim
stratus(g)
  .around(inertiaMiddleware(ia))
  .mount(group("/api").render(problemJson()).get("/users", users))
```

Without the flag the middleware would overwrite the API's renderer because
`flatten` passes the parent middleware to mounted routers.

## What Nimony 0.6.5 can and cannot catch

This determines what "500" means in practice.

- **Explicit faults** (`x.fail(internal(...))`) always work: `answer`
  (`router.nim`) renders them through the mounted renderer.
- **`ErrorCode` raises** are caught by `answer`'s `except ErrorCode` arm. A
  handler can only raise one from inside a `try`; uncaught `ErrorCode` calls
  are a compile error in a passive handler.
- **Panics are fatal.** A failed bounds check or assertion calls
  `system.panic`, which writes to stderr and exits the process
  (`cExit(1)`); there is no unwinding to catch. A handler bug of that kind
  cannot become a 500 page in 0.6.5. Do not claim otherwise in docs or
  tests.
- **There is no stack trace.** `std/stacktraces.stackTracesAvailable` is
  `defined(nimNoLibc) and defined(amd64)`; on the C backend it is false, and
  on this Apple Silicon (arm64) host it is false on the native backend too.
  The probe returns `false` and `getStackTrace()` returns `""`.
- **There is no raise hook or `getCurrentException`.** Nimony has `ref`
  exception types with fields (`{.raises: ref ParseError.}`), so a value can
  carry a message, but there is no runtime-captured exception object and no
  automatic trace. `answer` still has a `ref`-exception arm as a defensive
  guard for errors raised outside a plain handler (middleware, runtime
  helpers); the normal handler path is explicit faults and `ErrorCode`.

Consequences: the 500 page is for explicit faults and caught `ErrorCode`s; it
does not turn an arbitrary defect into a page. `serveConn` still only keeps
connection-level errors. This is a toolchain limitation, not a bug in the
bridge.

### 413 and requests that never reach dispatch

`tooLarge` is answered in `serveConn` before `answer` runs, so the Inertia
bridge is not installed: a 413 is `problem+json` even on an Inertia visit.
The same is true for failures before an `Exchange` exists. Covering those
would require a root renderer at the serve layer; not part of this work.

## Diagnostics: request IDs (implemented), logs and traces (not implemented)

The response is for the user; the context is for the operator.

**Response**

- `status` and a safe `message` (`"Internal Server Error"`, not `$e`).
- `requestId` (a glyph v7 UUID; also returned as `X-Request-ID` by
  `requestIdMiddleware`).
- `detail` only for statuses below 500, and never for `Internal`. This is
  already true of `problemJson`, `faultText` and the Inertia page.
- No file paths, SQL, environment values, stack frames, or enum names.

**Log** (structured, one line per error)

- timestamp, `requestId`, method, path, status, duration.
- the error code (`$e` for an `ErrorCode`), plus route/component when known.
- `trace: ""` plus a reason such as `"unavailable: C backend"` — never a
  fake or partial trace.
- server/build version, so a trace can be matched to symbols.
- destination: stderr/container logs or the app's log sink; not the response.

**Where it goes**

- `requestIdMiddleware` accepts an incoming `X-Request-ID` only when it parses
  as a canonical UUID (canonicalised to lowercase); anything else is replaced
  with a fresh glyph v7 id. It binds the value in the request scope and echoes
  it on the answered response, so 404s and rendered 500s carry it. It runs
  after dispatch has an `Exchange`; a 413 answered in `serveConn` before the
  dispatch does not carry an id yet.
- Log in `answer`'s catch or in `serveConn`. Do **not** use an `onResponse`
  middleware for this: a raised error unwinds past `next(x)`, so
  post-processing never sees the 500. `requestIdMiddleware` stages its header
  on `x.pending` before `next` for exactly that reason.
- Do **not** add a debug flag that puts the trace in the page. The trace is
  for the log, always; a local-only exception is too easy to enable by
  accident and would break the contract above.
- A real trace needs a raise-time hook (toolchain exception object or a C
  `execinfo` shim) and symbols; do not block the error page on it.

**Where each thing goes**

| Data | Response | Log |
|---|---|---|
| status, safe message | yes | yes |
| `requestId` | yes (header + prop) | yes |
| error code | no (or a generic code) | yes |
| stack trace | **no** | yes, if available |
| file paths, SQL, env | no | redact |

## Tests and acceptance

Unit (`tests/test_inertia_errors.nim`, plus the page/middleware tests):

- Missing route and `x.fail(notFound(...))`: 404 page with `X-Inertia`,
  `Vary`, component `Error`, `status`, `detail`, shared props.
- 403 page with its own detail.
- Explicit 500: `status 500`, component `Error`, no `detail`, no fault text.
- Full-page 404: `text/html`, shell with `data-page`, `Error` embedded.
- API subtree with `.render(problemJson())`: still `application/problem+json`;
  a 500 there omits `detail` and never contains `$e`.
- Stale version: 409 + `X-Inertia-Location`, no page.
- `errorComponent = ""`: the bridge is off and faults stay `problem+json`.
- `respondPage(..., status = 404)`: JSON and HTML keep the status.

Integration (`tests/inertia_integration.sh`) checks the same responses with
`curl`: `/users/99` (404 page), `/admin` (403 page), `/boom` (500 without
detail), `/nope` as HTML and as an Inertia visit.

Browser acceptance:

- Clicking a link that 404s renders the `Error` page.
- `document.querySelector('#inertia-error-dialog')` is `null`.
- The URL and the status stay correct (no redirect to 200).
- A direct visit to `/nope` shows the same page as a full document load.

## Next steps

1. ~~`requestId` on `Exchange`, sanitized and echoed in `emit`.~~ Done:
   `requestIdMiddleware` and `requestId(x)` live in `stratus/http/requestid`.
2. Structured 500 logging in `answer`/`serveConn`, with the toolchain
   limitation reported honestly (`trace: "unavailable: C backend"`).
3. A `debug` flag on the adapter or the server, default false, for verbose
   logging only; it must not put the trace in the page.
4. If the toolchain grows a raise-time hook, put the trace in the log, never
   in the page.

## Related reading

- `docs/inertia.md` — protocol guide and current limitations.
- `drift/docs/roadmap.md` — client contract and the JSON strategy note.
- `@inertiajs/core` `src/response.ts` (`isInertiaResponse`,
  `handleNonInertiaResponse`) and `src/dialog.ts` (the modal).
- `nimony-src/lib/std/stacktraces.nim` — backend gate and the amd64-only
  walker.
- `nimony-src/lib/std/system/panics.nim` — panics are fatal, not catchable.
- `nimony-src/lib/std/errorcodes/errorcodes.nim` — `ErrorCode` is a bare
  enum; `raises` can also name one `ref` exception type.