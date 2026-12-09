# Inertia examples

Five Nimony servers and one Solid 2 client. `app` and `styled` mount the
same full routes and serve the same UI in `ui/`; only the HTML shell changes,
so the client survives that server swap unchanged. `hello` is intentionally
smaller: it has its own entry with one page and no navigation. `live` and
`session` add pulse and helm on top of the same page protocol.

| Example | Port | Entry | What it shows |
|---|---|---|---|
| `hello` | 18080 | `/src/views/hello.tsx` | The smallest page: one handler, one component, the default shell |
| `app` | 8080 | `/src/views/app.tsx` | Shared props, flash, validation errors, a merged and an infinite-scroll feed, a once prop, path params, a 303, error pages (404/403/500), `/labs` for the client helpers and `/labs/props` for optional/deferred props |
| `styled` | 18082 | `/src/views/app.tsx` | The same routes and UI, with a custom `RootTemplate` (the static-SSR seam) |
| `live` | 18084 | `/src/views/live.tsx` | Live props over pulse: two tabs, one message prop, `toOthers` |
| `session` | 18086 | `/src/views/session.tsx` | helm sessions: flash, validation errors, fragment redirect |

The shared demo data and handlers live in `examples/inertia/demo.nim`:
`demoHome`, `usersIndex`, `usersShow`, `subscribeForm`, `subscribe`,
`demoDenied`, `demoFailure` and `demoRoutes`. `app` and `styled` only supply
their own `home` (message and title) and their shell.

## The adapter lives in the middleware

No handler receives the `Inertia` value. `inertiaMiddleware(ia)` binds it into
the request scope and every handler ends in `x.respond(p)`. The adapter
(and a custom `RootTemplate`) is one expression at the composition root. If a
handler answers without the middleware, the response is a 500 that names the
missing binding.

## Run the client

In development the Nimony servers write the HTML shell and Vite serves the
`/src/views/app.tsx` module; opening `:8080` directly gives a blank page on
purpose. When `ui/dist` exists (the Vite build), `app` and `styled` serve it
themselves: they pass `inertia(ui = "examples/inertia/ui/dist/assets")` and
the adapter answers `/assets/*` from memory and links the extracted CSS, so
`STRATUS_INERTIA_ENTRY=/assets/app.js` needs no proxy. `hello` stays dev-only.
The `ui` path is relative to the CWD: run the binary from the repo root.

```sh
cd ui
pnpm install

# each example needs its own Vite (own port, own dep cache)
PORT=5173 STRATUS_TARGET=http://localhost:8080  pnpm dev -- --bypass-lock  # app
PORT=5174 STRATUS_TARGET=http://localhost:18080 pnpm dev -- --bypass-lock  # hello
PORT=5175 STRATUS_TARGET=http://localhost:18082 pnpm dev -- --bypass-lock  # styled
PORT=5176 STRATUS_TARGET=http://localhost:18084 pnpm dev -- --bypass-lock  # live
PORT=5177 STRATUS_TARGET=http://localhost:18086 pnpm dev -- --bypass-lock  # session
```

| Client | Server | Shows |
|---|---|---|
| http://localhost:5173 | `app` :8080 | shared props, flash, errors, merge, infinite scroll, once, 303, `/labs`, `/labs/props` |
| http://localhost:5174 | `hello` :18080 | the smallest page, no nav |
| http://localhost:5175 | `styled` :18082 | the full UI under a custom `RootTemplate` |
| http://localhost:5176 | `live` :18084 | open two tabs; send a message and both update |
| http://localhost:5177 | `session` :18086 | flash and errors survive a redirect; fragment redirect |

`STRATUS_TARGET` points the proxy at whichever server you want (default
`http://localhost:8080`). `PORT` sets the Vite port and its `.vite-<PORT>`
dependency cache. `--bypass-lock` is needed because Vite 8 allows one dev
process per project; each instance has its own cache, so they do not race.

The client imports `@nimgular/drift` from `../../../../drift` (the workspace
sibling). pnpm materialises that `file:` dependency as a **copy**, so a change
in drift needs two steps:

```sh
cd ../../../../drift && pnpm build        # dist/
cd - && pnpm install --force --offline    # refresh the copy in ui/node_modules
```

A stale copy (or an old `.vite-<PORT>` dep cache) is the usual reason the
example keeps the old behaviour after a rebuild. If it still looks stale,
start Vite with `pnpm dev -- --force` and hard-reload the browser.

## Build and run a server

The toolchain needs the `std/json` that exports `nifcore` and makes
`readError` public, which is what `jot` uses:

```sh
export PATH="$HOME/Development/projects/nimony-src/bin:$PATH"
mkdir -p bin

nimony c -o:bin/inertia-hello  examples/inertia/hello/main.nim   # :18080
nimony c -o:bin/inertia-app    examples/inertia/app/main.nim     # :8080
nimony c -o:bin/inertia-styled examples/inertia/styled/main.nim  # :18082
# inertia-live (:18084, needs pulse) and inertia-session (:18086, needs
# helm+anchor) are full-stack demos: they live in the nim-nation/examples
# repo (apps/inertia-live, apps/inertia-session), not here.
```

`STRATUS_PORT` changes the port; `STRATUS_INERTIA_ENTRY` changes the module
the shell points to (`/assets/app.js` in bundle mode);
`STRATUS_BODY_LIMIT` changes the 413 threshold (the integration script uses
64 to exercise the pre-dispatch path). `app` and `styled` default to
`/src/views/app.tsx`; `hello` defaults to `/src/views/hello.tsx`. `app` and
`styled` pass the constant `examples/inertia/ui/dist/assets` (relative to the
CWD); absent, the set is empty and Vite serves.

## What the demo proves with curl

```sh
# first paint: HTML with the page embedded
curl -i localhost:8080/

# an Inertia visit: the same page as JSON
curl -i -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' localhost:8080/

# a stale asset version: 409 + X-Inertia-Location
curl -i -H 'X-Inertia: true' -H 'X-Inertia-Version: 0' localhost:8080/users

# a partial reload: only the prop that was asked for (Labs/Props defers stats)
curl -s -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  -H 'X-Inertia-Partial-Component: Labs/Props' \
  -H 'X-Inertia-Partial-Data: stats' localhost:8080/labs/props

# infinite scroll: scrollProps + the merge path
curl -s -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' localhost:8080/feed

# a successful post is a 303 for the client to follow
curl -i -X POST -H 'Content-Type: application/json' \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  -d '{"name":"Ada","email":"ada@example.com"}' localhost:8080/subscribe

# error pages: a handler 404 is the Error component with the real status
curl -i -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' localhost:8080/users/99

# a 403 and a 500 page (the 500 hides its detail)
curl -i -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' localhost:8080/admin
curl -i -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' localhost:8080/boom

# a typo URL, full navigation: the branded HTML shell with status 404
curl -i localhost:8080/nope

# /labs: the server tick proves a poll hit the server
curl -s -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' localhost:8080/labs
# /labs/props: 'stats' is deferred, 'lazy' is optional
curl -s -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' localhost:8080/labs/props
# Form: a 303 that carries the posted note back
curl -i -X POST -H 'Content-Type: application/json' \
  -d '{"note":"hola"}' localhost:8080/labs/submit
# useHttp: the endpoint echoes the name it received
curl -s -X POST -H 'Content-Type: application/json' \
  -d '{"name":"Ada"}' localhost:8080/labs/api
```

The `/labs` split is part of the lesson: core re-requests every deferred prop
on each visit, so `/labs` (which polls) declares none and `/labs/props` owns
them. [docs/inertia.md](../../docs/inertia.md) has the rule and the escape
hatch (`only: ['message', 'stats']`).

## Live props and sessions

```sh
# live: the page metadata and a message
curl -s -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' localhost:18084/
curl -s -X POST -H 'Content-Type: application/json' \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' -H 'X-Socket-Id: tab' \
  -d '{"text":"hello"}' localhost:18084/messages

# session: errors and flash survive a redirect
curl -s -i -c /tmp/sid -X POST -H 'Content-Type: application/json' \
  -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  -d '{"name":"Ada","email":"bad"}' localhost:18086/subscribe
curl -s -b /tmp/sid -H 'X-Inertia: true' -H 'X-Inertia-Version: 1' \
  localhost:18086/subscribe
```

`tests/inertia_extras.sh` in the `nim-nation/examples` repo runs the same checks end to end.

## Error pages

`app` and `styled` serve `ui/src/pages/Error.tsx` (with `Layout`): a
fault under `inertiaMiddleware` keeps its status (404/403/500) and renders
the component like any page. The Home page links to all three cases plus a
missing route. `hello` resolves the same component name to
`ui/src/views/hello-error.tsx`, which has no Layout because the minimal
server does not mount `/users` or `/subscribe`.

The renderer is `inertiaFaults(ia)`, built once and installed only when the
route has not mounted its own renderer. An API subtree inside the app keeps
`problemJson()` with `.render(problemJson())`. See
[the error-page contract](../../docs/inertia-error-handling.md) for the
Nimony limits (no stack traces; panics are fatal) and the deferred request ID
work.
