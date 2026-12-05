# Inertia error pages: server contract and design

**Status:** proposed, not implemented. This is a handoff document for the
error-handling work. The example-side fix (hello/styled route surface) is
already applied; the server contract below is still open.

## Handoff checklist

1. Add `status: int = 200` to both `respondPage` overloads and factor a
   `pageResponse(...): Response` helper.
2. Add `errorComponent` to `Inertia` (default `"Error"`) and an
   `Error.tsx` page.
3. Install an Inertia-aware `FaultRenderer` in `inertiaMiddleware` **before**
   `next(x)` (see "Install an Inertia-aware fault renderer").
4. Add unit and integration tests for 404/500 as an Inertia page and as a
   full-page HTML response.
5. Update `docs/inertia.md`, the example entries, and the limitation list.

## Why this exists

A 404 or 500 below `inertiaMiddleware` is currently rendered as
`application/problem+json` without an `X-Inertia` header. Inertia treats that
as an invalid Inertia response and opens its diagnostic modal:

> All Inertia requests must receive a valid Inertia response, however a plain
> JSON response was received.
> `{"type":"about:blank","title":"Not Found","status":404,"detail":"GET /users"}`

That modal is a development diagnostic, not a product surface. A Laravel +
Inertia app renders a normal error page instead: the exception handler detects
`X-Inertia`, returns the app's error component with the real status code, and
the client swaps it in like any other page. We want the same behavior.

## Reproduction

With the example servers running:

```sh
# Inertia visit to a missing route: plain JSON, no X-Inertia
curl -i -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  localhost:18080/users

# Handler-level 404 on the full demo: same shape
curl -i -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  localhost:8080/users/99
```

Both answer:

```http
HTTP/1.1 404 Not Found
Content-Type: application/problem+json
Vary: X-Inertia
```

In the browser, click any link that reaches such a response. The client opens
`<dialog id="inertia-error-dialog">` with the message above. The dialog comes
from `@inertiajs/core` (`src/dialog.ts`, `handleNonInertiaResponse`), not from
drift's `ErrorPage` boundary.

A successful visit answers differently:

```http
HTTP/1.1 200 OK
Content-Type: application/json; charset=utf-8
X-Inertia: true
Vary: X-Inertia
```

## Current implementation

- `src/stratus/http/inertia/page.nim` — `respondPage` always answers 200 and
  sets `X-Inertia: true` only on the JSON branch. There is no status
  parameter.
- `src/stratus/http/inertia/middleware.nim` — handles the asset-version
  handshake (409 + `X-Inertia-Location`) and adds `Vary`. It does not touch
  fault responses.
- `src/stratus/http/types.nim` — `problemJson()` is the default
  `FaultRenderer` for every router/app. It is correct for an API subtree.
- `src/stratus/http/router.nim` — an unmatched route runs the owning
  subtree's fallback chain and ends in `x.fail(notFound(...))`; a handler that
  answers nothing gets the same 404.
- `src/stratus/http/exchange.nim` — `respond` is **first answer wins**:
  `if x.answered: return`. A middleware cannot simply call `respond` after
  `next(x)` to replace a response.
- `tests/inertia_integration.sh` — checks the 404 status for `/users/99` but
  not that the body is a valid Inertia response.

The example-side trigger (now fixed) was that `hello` and `styled` only
mounted `GET /` while the shared UI linked to `/users` and `/subscribe`.
That produced 404s on every navigation. It is independent of the contract gap:
`app` still answers 404 problem JSON for `/users/99` and for any typo URL.

## The contract

Inertia's client decides how to process a response with one check:

```ts
isInertiaResponse() {
  return this.hasHeader('x-inertia')
}
```

If the header is present, the body is a page object and the status may be
`>= 400`; core fires `onHttpException` and then renders the page. If the header
is absent, core falls back to `handleNonInertiaResponse` and shows the modal.

Therefore: **under an Inertia subtree, a fault that should be visible to the
user must become an Inertia page with the original status and
`X-Inertia: true`.** The default `problemJson` remains right for API
subtrees that do not mount `inertiaMiddleware`.

## Target behavior

| Request | Route/status | Response |
|---|---|---|
| Inertia visit (`X-Inertia: true`) | 404 missing route | 404, `X-Inertia: true`, page `Error` with `status` |
| Inertia visit | 404 from `x.fail(notFound(...))` | same |
| Inertia visit | 500 from an unhandled handler bug | 500, `X-Inertia: true`, page `Error` (no stack trace) |
| Inertia visit | 403/401/422 fault | same, with the real status |
| Inertia visit | 409 stale version | unchanged: 409 + `X-Inertia-Location`, no error page |
| Full page navigation | 404/500 | 404/500 HTML shell with the same `Error` page embedded |
| API subtree (no inertia middleware) | any fault | unchanged `problem+json` |
| Successful visit | 200/303 | unchanged |

## Proposed API

### 1. Page responses carry a status

```nim
proc respondPage*(x: Exchange; ia: Inertia; p: Page; status: int = 200) =
  ## Page response, pure form. status is preserved for JSON and HTML.
  if p.component.len == 0:
    x.fail(internal("inertia: the page has no component"))
    return
  let info = requestInfo(x)
  let body = pageJson(ia, x, p, info)
  if info.isInertia:
    var r = json(body, status)
    r.headers.setHeader("X-Inertia", "true")
    addVary(r)
    x.respond(r)
  else:
    var r = text(shellHtml(ia, x, p, body), status)
    r.headers.setHeader("Content-Type", "text/html; charset=utf-8")
    addVary(r)
    x.respond(r)

proc respondPage*(x: Exchange; p: Page; status: int = 200) =
  ## Bound form, same status behavior.
  case x.scope.local(kInertia)
  of Ok(ia): respondPage(x, ia, p, status)
  of Err(e): x.fail(internal("inertia: adapter not bound; mount inertiaMiddleware(ia) (" & $e & ")"))
```

`json(body, status)` and `text(body, status)` already exist in
`src/stratus/http/types.nim`. Factor the response construction into a
`pageResponse(...): Response` helper so the fault renderer can reuse it
without going through `x.respond`.

### 2. The adapter names its error component

```nim
type Inertia* = ref object
  version*: string
  title*: string
  id*: string
  entry*: string
  root*: RootTemplate
  shared*: seq[SharedProp]
  errorComponent*: string   # default "Error"; "" disables the bridge

proc inertia*(version = ""; title = ""; id = "app";
              entry = "/src/views/app.tsx";
              shared: seq[SharedProp] = @[];
              errorComponent = "Error"): Inertia =
  ...
```

Alternative: `withErrorPage(ia, "Error")`. Keep the constructor consistent
with `withRoot` if a separate builder reads better.

### 3. Install an Inertia-aware fault renderer

Do this **before** `next(x)`, not after. It uses the existing
`Exchange.renderer` seam and does not fight the first-answer-wins rule.

```nim
func inertiaMiddleware*(ia: Inertia): Middleware =
  let version = ia.version
  let errorComponent = ia.errorComponent
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      x.scope.bindLocal(kInertia, ia)
      let info = requestInfo(x)
      let stale = info.isInertia and x.methodName() == "GET" and
        version.len > 0 and info.version != version
      if stale:
        var r = inertiaLocation(currentUrl(x))
        addVary(r)
        x.respond(r)
        return

      if errorComponent.len > 0:
        x.renderer = renderer(proc (f: Fault): Response {.closure.} =
          let status = statusOf(f)
          let p = page(errorComponent)
            .put("status", status)
            .put("message", titleOf(f))
            .put("detail", detailOf(f))
          pageResponse(ia, x, p, status))

      next(x)
      if x.isAnswered:
        addVary(x.pending)
```

Notes:

- The router sets `x.renderer` to the subtree renderer before invoking the
  chain (`router.nim`, `dispatch`), so the middleware can overwrite it for
  this request. The 404 fallback also runs the chain, so missing routes are
  covered.
- The closure captures `x` and `ia`. The exchange is request-scoped, so that
  is safe; do not store it anywhere with a longer lifetime.
- Check Nimony 0.6.5's effect annotations: the handler is `{.passive.}`, and
  `pageResponse` must be callable from it. `respondPage` already is.
- If the effect checker rejects the nested closure, the fallback is a
  per-request `x.renderer` proc that captures only the adapter and the small
  request info it needs (`isInertia`, url, headers) instead of `x`.

### 4. Do not leak internals

`detailOf(internal(...))` is `f.trace`. In production, map 500 to a generic
message and log the trace server-side. A simple first version: include
`detail` only for statuses below 500, or behind a `debug` flag on the adapter.
Do not put stack traces in page props by default.

### 5. Client error page

Add `ui/src/pages/Error.tsx` and make every entry that mounts
`inertiaMiddleware` resolve it (app, styled, and hello's minimal entry):

```tsx
import type { JSX } from '@solidjs/web'
import Layout from '../views/Layout'

type ErrorProps = {
  status?: number
  message?: string
  detail?: string
}

export default function Error(props: ErrorProps): JSX.Element {
  return (
    <section class="hero">
      <p class="eyebrow">Error {props.status ?? 500}</p>
      <h1>{props.message ?? 'Something went wrong'}</h1>
      <p class="lede">{props.detail ?? 'The page could not be loaded.'}</p>
      <a class="button" href="/">Back home</a>
    </section>
  )
}

Error.layout = Layout
```

For hello's entry, either resolve `Error` directly (no Layout) or disable the
bridge with `errorComponent = ""`. Do not mount an error component the entry
cannot resolve: drift would throw `unknown page "Error"` and show its own
boundary.

## Why not replace the response after `next`?

The obvious sketch is:

```nim
next(x)
if info.isInertia and x.pending.status >= 400 and
   x.pending.headers.get("X-Inertia").len == 0:
  x.pending = pageResponse(ia, x, page("Error"), x.pending.status)
```

It works, but it mutates `x.pending` behind `respond`'s back. `respond` is
documented as first-answer-wins, and a middleware overwriting the answer makes
the invariant harder to reason about. If this shape is chosen anyway, add an
explicit `Exchange.replace` (documented as post-processor only) instead of
poking the field. The renderer swap above is the cleaner seam: the fault is
rendered once, by the renderer, with the right status.

## Alternatives considered

1. **Client-only suppression** — set `onHttpException` to return `false` in
   drift's `Link` or in `config`. It hides the modal but leaves the user with
   no page and no navigation. Rejected as a product answer; it can be a
   temporary debugging switch.
2. **Catch-all route per app** — `.get("/*", errorPage)`. It misses handler
   `x.fail(notFound(...))`, needs a status overload anyway, and duplicates the
   policy in every app. Useful as an explicit route for special cases, not as
   the general mechanism.
3. **HTML error pages for every 404/500, even on Inertia visits** — the client
   would still show the modal because the response lacks `X-Inertia`.
4. **Change `problemJson` globally** — breaks API subtrees and the RFC 9457
   contract. Rejected.

## Tests and acceptance

Unit (`tests/test_inertia_errors.nim` or extend `test_inertia_render.nim`):

- `respondPage(x, ia, page("Error"), status = 404)` on an Inertia request:
  404, `X-Inertia: true`, `Vary: X-Inertia`, component `Error`.
- Same page on a browser request: 404, `text/html`, shell contains the page
  JSON and the entry.
- Missing route under `inertiaMiddleware`: 404 Inertia page, not
  `application/problem+json`.
- Handler `x.fail(notFound(...))`: same.
- API subtree without the middleware: unchanged problem JSON.
- Stale version still 409 + `X-Inertia-Location`; no error page.
- 500 page does not include the trace by default.
- 500 detail does not contain the trace by default.

Integration (`tests/inertia_integration.sh`):

```sh
# missing user: a valid Inertia error page
curl -s -D - -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  localhost:8080/users/99
# expect 404, X-Inertia: true, "component":"Error", "status":404

# unknown URL, full navigation: branded HTML with status 404
curl -s -D - localhost:8080/nope
# expect 404 text/html and the Error page embedded

# unknown URL, Inertia visit
curl -s -D - -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  localhost:8080/nope
# expect 404, X-Inertia: true, Error
```

Browser acceptance:

- Clicking any route that 404s renders the `Error` page.
- `document.querySelector('#inertia-error-dialog')` is `null`.
- The URL and the status stay correct (no redirect to 200).
- A direct visit to `/nope` shows the same page as a full document load.

## Files to touch

- `src/stratus/http/inertia/page.nim` — status parameter, `pageResponse`.
- `src/stratus/http/inertia/config.nim` — `errorComponent`, doc comment.
- `src/stratus/http/inertia/middleware.nim` — install the fault renderer.
- `src/stratus/http/types.nim` — maybe export a small `pageResponse` helper or
  keep it in inertia.
- `tests/test_inertia_errors.nim` (new), `tests/test_inertia_middleware.nim`,
  `tests/test_inertia_render.nim`, `tests/inertia_integration.sh`.
- `examples/inertia/ui/src/pages/Error.tsx` (new), entries `app.tsx` and
  `hello.tsx`.
- `docs/inertia.md` — remove the "no error page" limitation once done.

## Interaction with the examples (1B)

The example fix is already in place:

- `hello` uses its own entry `ui/src/views/hello.tsx` and page
  `ui/src/pages/Hello.tsx`; it has one handler and no navigation.
- `app` and `styled` share `examples/inertia/demo.nim` and mount the same
  routes; only their `home` message/title and shell differ.

This removes the dead links on 5174/5175. It does not fix the server contract:
`/users/99` on `app` and any typo URL still reach `problemJson` until the
error-page work above lands.

## Open questions

- Should the error component be per adapter, per route, or a global default?
  Per adapter matches `withRoot` and keeps API subtrees independent.
- Should `errorComponent = ""` be the default until every entry resolves
  `Error`, or should the default be `"Error"` and the examples opt in
  explicitly? A Laravel-ish default is `"Error"`; the trade-off is that a
  missing component becomes a client-side `unknown page` error.
- What is the exact prop shape? `status`, `message`, `detail` is enough for a
  first version. A `retry` or `back` URL could be useful but is app policy.
- Should the renderer be installed for all requests in the subtree (so direct
  browser visits get an HTML error page too) or only for `info.isInertia`?
  The recommendation is all requests; the HTML branch is already supported.
- How does this interact with `Accept: application/json` clients that are not
  Inertia? They should live in an API subtree without `inertiaMiddleware`.

## Related reading

- `docs/inertia.md` — protocol guide and current limitations.
- `drift/docs/roadmap.md` — client contract and the JSON strategy note.
- `@inertiajs/core` `src/response.ts` (`isInertiaResponse`,
  `handleNonInertiaResponse`) and `src/dialog.ts` (the modal).
