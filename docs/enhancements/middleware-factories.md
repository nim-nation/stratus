# Fábricas de middleware en otros stacks

**Estado:** referencia comparativa, no API oficial; los bocetos de Bun nativo y Elysia no se compilaron en este repo. Índice: [roadmap](roadmap.md).

Las formas de abajo comparan el patrón
`configuración → next → handler`; cada framework lo expresa a su manera.

**Advertencia de verificación:** el caso de Go es el patrón canónico de
`net/http`. Express y Axum son APIs estándar. Los ejemplos de Bun nativo y
Elysia son bocetos: no se compilaron en este repo, así que pueden necesitar
ajustes de tipos/imports.

## stratus

```nim
type Middleware* = proc (next: Handler): Handler {.closure, noSideEffect.}

func withServerTag(tag: string): Middleware =
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      next(x)
      if x.isAnswered:
        x.pending.setHeader("x-server", tag)

app.around(withServerTag("demo"))
```

- La fábrica corre en `seal()`; el `Handler` que devuelve corre por request.
- `next(x)` suspende/reanuda por debajo, pero se lee síncrono.

## Go

El equivalente estructural más directo:

```go
func WithServerTag(tag string) func(http.Handler) http.Handler {
    return func(next http.Handler) http.Handler {
        return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
            w.Header().Set("X-Server", tag)
            next.ServeHTTP(w, r)
        })
    }
}

http.ListenAndServe(":8080", WithServerTag("demo")(mux))
```

- Fábrica: `func(config) func(http.Handler) http.Handler`.
- `next` es un `http.Handler`; `w` + `r` son el exchange.
- Después de `next.ServeHTTP` corre código, pero headers/status ya se
  enviaron. Para cambiar la respuesta después hay que envolver el
  `ResponseWriter`.

## Express

Express no tiene un tipo “fábrica de middleware”. La fábrica es una función
normal que devuelve el middleware:

```js
function withServerTag(tag) {
  return function (req, res, next) {
    res.setHeader('X-Server', tag);
    next();
  };
}

app.use(withServerTag('demo'));
```

- El middleware real es `(req, res, next)`.
- `next()` no es `await next`: el código después no es confiable como
  “después de la respuesta”. Para post-proceso se usa `res.on('finish', ...)`
  o se envuelve `res.end`.

## Bun nativo (`Bun.serve`)

No trae middleware; se compone el `fetch`:

```js
const withServerTag = (tag) => (handler) => async (req) => {
  const res = await handler(req);
  const headers = new Headers(res.headers);
  headers.set('x-server', tag);
  return new Response(res.body, { status: res.status, headers });
};

Bun.serve({
  port: 3000,
  fetch: withServerTag('demo')(async (req) => new Response('ok')),
});
```

- Forma: `(config) => (handler) => (req) => Response`.
- `handler` es el `next`.
- Es un patrón de composición, no una API de middleware del runtime.

## Elysia

Elysia usa lifecycle hooks y plugins, no un `next` explícito:

```ts
import { Elysia } from 'elysia';

const withServerTag = (tag: string) => (app: Elysia) =>
  app.onAfterHandle(({ set }) => {
    set.headers['x-server'] = tag;
  });

new Elysia()
  .use(withServerTag('demo'))
  .get('/', () => 'ok')
  .listen(3000);
```

- `.use(...)` recibe un plugin, no un handler.
- `onBeforeHandle` puede cortar devolviendo una respuesta.
- `onAfterHandle` / `onResponse` son el “después”.

## Axum

Axum usa `tower`; la forma cómoda es `from_fn_with_state`:

```rust
use axum::{
    extract::{Request, State},
    http::HeaderValue,
    middleware::{self, Next},
    response::Response,
    routing::get,
    Router,
};

async fn with_server_tag(
    State(tag): State<String>,
    request: Request,
    next: Next,
) -> Response {
    let mut response = next.run(request).await;
    response
        .headers_mut()
        .insert("x-server", HeaderValue::from_str(&tag).unwrap());
    response
}

let app = Router::new()
    .route("/", get(|| async { "ok" }))
    .layer(middleware::from_fn_with_state(
        "demo".to_string(),
        with_server_tag,
    ));
```

- `next` es `Next`; se llama con `next.run(request).await`.
- La configuración va por `State` o por un `Layer` propio.
- Se puede cortar devolviendo una `Response` sin llamar a `next`.
- Es async/coloreado; stratus usa procs passive.

## Tabla

| Stack | Fábrica | `next` | Registro | Después |
|---|---|---|---|---|
| stratus | `func(cfg): Middleware` | `next(x)` | `.around(...)` | mutar `x.pending` |
| Go | `func(cfg) func(http.Handler) http.Handler` | `next.ServeHTTP(w,r)` | envolver el handler | código después; headers ya enviados |
| Express | `function(cfg) { return (req,res,next) }` | `next()` | `app.use(...)` | `res.on('finish')` |
| Bun nativo | `(cfg) => (handler) => (req) => Response` | `await handler(req)` | componer `fetch` | nueva `Response` |
| Elysia | `(cfg) => plugin` | hooks del framework | `.use(plugin)` | `onAfterHandle` / `onResponse` |
| Axum | `from_fn_with_state(state, fn)` o `Layer` | `next.run(req).await` | `.layer(...)` | mutar la `Response` |

## Conclusión

- **Go** es el gemelo estructural de stratus: `func(cfg) func(Handler) Handler`.
- **Axum** es el más cercano en semántica (`Next` + respuesta mutable), pero
  async y con `tower`.
- **Bun nativo** comparte la forma curried, pero no es una API de middleware.
- **Express** usa callback `next`; el post-proceso real necesita
  `res.on('finish')`.
- **Elysia** usa hooks de ciclo de vida; no hay `next` explícito.