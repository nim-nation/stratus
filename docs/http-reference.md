# stratus/http — referencia de uso

Esta es la referencia del kernel HTTP: qué hay, cómo se usa y, sobre todo,
cuándo **no** usarlo. La guía de estilo está en
[composition.md](composition.md); el diseño y las restricciones del
compilador, en [backend-design.md](backend-design.md). Inertia tiene su
propia guía en [inertia.md](inertia.md).

Los snippets de esta página se mantienen compilables en `examples/` o en
`tests/`. Un snippet que no está en ninguno de los dos es deuda de
documentación, no documentación.

## Principios

- Los valores son valores: `Request`, `Response`, `Fault`, `Page`.
- Un handler no devuelve nada: escribe en el `Exchange`.
- Un solo terminal por handler: `respond`, `respondJson`, `respondPage` o
  `fail`. `x.respond(view)` y `x.respond(page)` son el mismo verbo para una
  vista; `respondPage` queda como alias. La primera respuesta gana; una
  segunda se ignora.
- La representación de un `Fault` se elige **montando** un `FaultRenderer`,
  no mirando el estilo de la app.
- El kernel no conoce Inertia, jot, SQL ni el cliente. `stratus/http` es el
  umbrella de la capa; los módulos `types`, `exchange`, `json`, `middleware`,
  `router`, `assets` y `view` son el kernel y compilan sin Inertia ni `glyph`
  (`ci/check_kernel_independence.sh`). El middleware de request ids es un
  módulo de la capa (`stratus/http/requestid`) y sí usa `glyph`.

## Headers

```nim
var h: Headers = @[]
h.add("Content-Type", "text/plain")
h.setHeader("X-Trace", "abc")     # reemplaza si existe, si no agrega
h.get("content-type")             # "text/plain"; case-insensitive
h.has("x-trace")                  # true
h.getAll("Set-Cookie")            # todas las coincidencias, en orden
```

- `get` es case-insensitive y devuelve la **primera** coincidencia; `has`
  indica presencia (aunque el valor sea vacío). `getAll` devuelve todas;
  `Set-Cookie` y `Cookie` pueden repetirse.
- `setHeader` reemplaza la primera coincidencia; si no hay, agrega.
- `add` siempre agrega, incluso si el nombre ya existe.
- En una `Response`, `setHeader` es el mismo reemplazo; `withHeader` **agrega**
  (ver abajo). Si el nombre puede existir, usá `setHeader`.

## Response

```nim
empty(204)                                  # sin body; 204/304/redirect
text("ok")                                  # text/plain; charset=utf-8
json("{\"ok\":true}", 201)                  # JSON ya serializado
stream(openReader("big.bin"), 200, "application/octet-stream")
upgrade("websocket")                        # 101; entrega los streams crudos en x.onUpgrade(hook)
redirect("/login")                          # 303 + Location
text("ok").withHeader("X-Demo", "1")        # agrega un header
```

| Constructor | Cuándo | Cuándo no |
|---|---|---|
| `empty(status = 204)` | 204, 304, respuestas solo de headers | Cuando el cliente espera un body |
| `text(s, status = 200)` | Texto pequeño/mediano en memoria | Bodies grandes o de tamaño desconocido |
| `json(s, status = 200)` | JSON ya serializado (jot/std/json) | Valores que `respondJson` puede serializar |
| `stream(reader, ...)` | Archivos, bodies grandes, tamaño desconocido | Strings chicos; `Reader` es move-only |
| `upgrade(proto)` | Hand-off crudo post-101 con `x.onUpgrade(hook)` | No es un WebSocket completo: sin framing ni hash de accept; el hook es dueño de los streams (`takeStreams`). Ver `tests/test_upgrade.nim` |
| `redirect(location, 303)` | Después de un POST/PUT/PATCH, o un redirect same-app | Destino externo desde una visita Inertia: usá `inertiaLocation` |
| `withHeader` | Agregar un header nuevo/token | Reemplazar un header existente: usá `setHeader` |

`Response` es move-only por el `Reader`. Un post-procesador recibe
`var Response`; no la copies.

`respond` conserva las cabeceras que ya estaban en `x.pending`. Por eso un
`setCookie` (de `anchor`) antes de `x.respond(...)` no se pierde. El body
pendiente sí se reemplaza.

## Fault y FaultRenderer

`Fault` dice **qué** pasó; no tiene status ni body. La representación la
decide el renderer montado.

```nim
proc getUser(x: Exchange) {.passive.} =
  if missing:
    x.fail(notFound("user 42"))       # 404
  elif not allowed:
    x.fail(forbidden("admins only"))  # 403
  elif bad:
    x.fail(invalid("id", "must be positive"))  # 422
  else:
    x.respond(text("ok"))
```

| Fault | Status | Detail seguro |
|---|---:|---|
| `notFound(what)` | 404 | `what` |
| `unauthenticated(reason)` | 401 | `reason` |
| `forbidden(rule)` | 403 | `rule` |
| `invalid(field, why)` | 422 | `field & ": " & why` |
| `conflict(detail)` | 409 | `detail` |
| `tooMany(retryAfterMs)` | 429 | `retry after Nms` |
| `tooLarge(limit)` | 413 | `body exceeds N bytes` |
| `internal(trace)` | 500 | **oculto** en `problemJson`, `faultText` e Inertia |

`statusOf`, `titleOf` y `detailOf` están exportados. `detailOf(internal(...))`
devuelve el trace **crudo**: sirve para el log y para tests, nunca para una
respuesta directa. Los renderers por defecto usan un detalle seguro y omiten
el campo `detail` de un 500.

### Elegir el renderer

```nim
let api = group("/api")
  .render(problemJson())
  .get("/users", listUsers)
let internal = group("/internal")
  .render(faultText())
  .get("/health", health)
let app = stratus(g).mount(api).mount(internal)
```

La forma recomendada es un grupo por prefijo. `mount("/api", routes()...)`
sigue siendo válido como forma de bajo nivel (un subárbol descartable o un
test), pero no para organizar módulos: no tiene nombre, no se anida y no se
reutiliza.

- `problemJson()`: RFC 9457 (`application/problem+json`). Es el default del
  router; usalo en subárboles API.
- `faultText()`: texto plano. Útil para healthchecks internos o CLIs.
- `inertiaFaults(ia)`: página `Error` de Inertia. Lo instala
  `inertiaMiddleware`; no lo montes a mano salvo que sepas qué hacés.

Un renderer propio se construye una vez, en `seal()`/la factory:

```nim
func prefixed(prefix: string): FaultRenderer =
  result = renderer(proc (x: Exchange; f: Fault): Response {.closure.} =
    if f.kind == Internal:
      text(prefix & titleOf(f), statusOf(f))
    else:
      text(prefix & detailOf(f), statusOf(f)))
```

Reglas:

- No captures `x` dentro de un renderer guardado en `x`: es un ciclo
  `Exchange → renderer → Exchange` que `atomicArc` no colecta.
- No construyas un renderer por request; la factory corre en `seal()`.
- `rendererSet` marca un renderer explícito. Un middleware de fallback debe
  comprobar `not x.rendererSet` antes de instalar el suyo.
- El renderer se hereda por subárbol: un grupo sin `.render` usa el del
  padre; un `.render` explícito del hijo gana. `rendererSet` viaja con la
  herencia.

## IntoResponse

`IntoResponse` es un concept puro: valor → `Response`.

```nim
type UserDto = object
  id: int
  name: string

proc intoResponse(u: UserDto): Response =
  json("{\"id\":" & $u.id & ",\"name\":\"" & u.name & "\"}")

x.respond(UserDto(id: 7, name: "Ada"))
```

- Usalo para un tipo de la app que siempre se representa igual.
- No lo uses para mapear errores de DB: eso es Breeze (`toFault`).
- No metas lógica de request en `intoResponse`: no recibe el `Exchange`.

## Vistas

Una página es un `View`: los bytes, su media type y los headers de
negociación. `Response` es lo que va al socket; `View` es lo que la página
es. folio produce uno desde un `Doc` y el adapter de Inertia desde un
`Page`; los dos terminan en el mismo verbo, `x.respond(view)`.

```nim
proc home(x: Exchange) {.passive.} =
  x.respond(document("<h1>Hola</h1>"))

proc api(x: Exchange) {.passive.} =
  x.respond(representation("{\"ok\":true}").withVary("Accept"))
```

- `document(html, status)` es la representación HTML;
  `representation(body, status)` es la de máquina (JSON). El productor
  decide cuál quiere la request: no hay un segundo verbo para "dinámico".
- `withVary(token)` declara la cabecera de negociación; `intoResponse`
  deduplica los tokens y es el único lugar donde una página fija
  `Content-Type`, `Vary` y `X-Content-Type-Options: nosniff`.
- `viewFaults(proc (x, f): View)` es el seam único de páginas de error: un
  404 de folio y la página `Error` de Inertia son el mismo `View`.
- `View` no lleva cache ni ETag: sin `Exchange` no hay 304. El cache vive
  donde hay bytes (ver Assets estáticos).
- El ejemplo compilado es `tests/test_view.nim`.

Cuándo no: no envuelvas un `Response` ya construido en un `View`; el
`Response` es el terminal de bajo nivel.

## Exchange y Request

```nim
let id = x.get(Path[int](name: "id"))
let q = x.get(Query[string](name: "q"))
let body = x.get(Body())               # Body.limit NO se aplica
let auth = x.header("Authorization")
let raw = x.queryParam("q")
```

| Necesidad | API | Ojo |
|---|---|---|
| Path tipado | `x.get(Path[int]/Path[string])` | inválido → `-1`/`""`; validá |
| Query tipado | `x.get(Query[int]/Query[string])` | `+` no se decodifica como espacio |
| Query crudo | `x.queryParam("q")` | decodifica `%xx`, no `+` |
| Header | `x.header("X")` | case-insensitive, primera coincidencia |
| Headers múltiples | `x.headerAll("Cookie")` | `Cookie`/`Set-Cookie` pueden repetirse |
| Body | `x.bodyText()` / `x.get(Body())` | el límite real es `Config.bodyLimit` |
| Método | `x.methodName()` | materializa el string solo si hace falta |
| ¿Respondido? | `x.isAnswered` | un middleware lo usa para no pisar |
| ¿Ruta matcheada? | `x.matched` | el router la setea; un 404 de handler no es un path sin ruta |
| Request id | `requestId(x)` | vacío si `requestIdMiddleware` no está montado |

`Body.limit` está reservado: hoy no se aplica. El servidor lee con
`Config.bodyLimit` y responde 413 antes del dispatch. Implementar un límite
por ruta requiere un extractor que devuelva `Result`, no un getter con
efectos.

`Request` es un valor para tests: `meth`, `methodTag`, `path`, `query`,
`headers`, `body`, `peer`. `serve.nim` llena `peer` con la IP del
cliente; detrás de un proxy hay que usar `X-Forwarded-For` como siempre.

### Testing sin socket

```nim
var g = newGraph()
let x = newExchange(
  Request(meth: "GET", methodTag: TagId(0'u32), path: "/users",
          query: "", headers: @[], body: "", peer: ""),
  resolver(g), newHttpTags())
getUser(x)
check(x.pending.status == 200)
```

El servidor no es necesario para probar un handler: `newExchange` y
`s.dispatch(x)`/`s.answer(x)` alcanzan.

## Responder

```nim
x.respond(text("ok"))                 # valor directo
x.respond(ok[int, Fault](42))         # Result Ok -> valor
x.respond(err[int, Fault](notFound("x")))  # Result Err -> fail
x.respondJson(dto)                    # std/json
x.respondJson(ok[dto, Fault](dto))    # Result-aware JSON
x.fail(forbidden("nope"))             # Fault -> renderer montado
x.respond(document("<h1>ok</h1>"))    # una página (View)
x.respond(page("Home").put("n", 1))   # Inertia: lee el adapter del scope
```

- `respond`/`respondJson`/`fail` escriben una sola vez. Si el exchange ya
  está respondido, la llamada se ignora.
- Un handler debería terminar en **una** de estas; no respondas y después
  llames `fail`.
- `respond` mergea las cabeceras de `pending`: `setCookie` antes de responder
  es correcto.
- `respondJson` usa `std/json`; si el tipo no tiene encoder, serializá con
  jot y usá `json(...)`.

## Router

Un grupo es un `Router` con un prefijo relativo. `group(prefix)` construye;
`mount` lo adjunta. El prefijo se compone en `seal()`, no por request. **Es
la forma recomendada para organizar módulos.** `mount("/api", routes()...)`
sin grupo sigue funcionando, pero es la forma de bajo nivel: no tiene nombre,
no se anida y no se reutiliza. El ejemplo compilable es
`examples/hello/main.nim`.

```nim
let api = group("/api")
  .around(requireApiKey())            # Middleware del grupo
  .render(problemJson())              # Renderer heredado por el subárbol
  .get("/users", listUsers)
  .post("/users", createUser)
  .get("/users/:id").before(auth).handle(getUser)
  .delete("/users/:id", deleteUser)
  .get("/admin")
    .before(auth)
    .onResponse(noStore())
    .handle(admin)

let app = stratus(g)
  .around(requestLogger())            # Middleware de app
  .before(auth)                       # Handler pre
  .onResponse(addServerHeader())      # ResponseFilter
  .mount(api)                         # /api/users, /api/admin, ...
```

Los handlers `requireApiKey`, `auth` y `admin` son ilustrativos; la misma
forma de grupo, con middleware y rutas reales, está compilada en
`examples/hello/main.nim`.

- `get/post/put/delete/patch(path, handler)` registran sin middleware de
  ruta.
- `get(path)`/`route(meth, path)` abren un `RouteDef` para `.before`,
  `.around`, `.onResponse` y `.handle(handler)`.
- `routes().route("GET", TagId, path)` existe para un tag explícito; para
  verbos desconocidos usá `route(meth, path)` (compara por string).
- `group(prefix)` no monta nada: devuelve un `Router` con ese prefijo.
  `mount(g)` usa `g.prefix`; `mount("/otro", g)` **compone** y da
  `/otro` + `g.prefix`.
- Los prefijos se normalizan: `"api"`, `"api/"` y `"//api//"` son
  `/api`; `""` y `"/"` son la raíz.
- Los grupos se anidan: `group("/api").mount(group("/v1"))` responde en
  `/api/v1/...`.
- Middleware y renderer se heredan por subárbol. Un `.render(f)` explícito
  del hijo pisa el del padre; `rendererSet` viaja con la herencia.
- Un 404 bajo `/api` corre la cadena y el renderer del grupo `/api`; uno
  bajo `/api/v1` usa el prefijo más largo. El fallback raíz es de la app.
- Los prefijos son **estáticos**: un `:param` en `group`/`mount` es error
  de `seal()` (`reParamInPrefix`). Ponelo en la ruta:
  `group("/tenants").get("/:tenant/users", list)`.
- `seal()` valida el grafo, ciclos de mounts, rutas duplicadas por **forma**
  y `:param` repetidos; devuelve `Result[Sealed, SealError]`. Un error de
  ruta es de arranque, no un 500. `/u/:id` y `/u/:userId` colisionan porque
  el trie tiene un solo hijo `:param` por nodo.
- `manifest(sealed)` lista `(meth, path)` ya aplanados; `routeCount(sealed)`
  cuenta. Son para tooling/logs, no para dispatch.

Cuándo no:

- No agregues un tipo `Group` aparte: un grupo es un `Router` con prefijo.
- No uses `mount("/", ...)` solo para dar middleware a una ruta; usá
  `RouteDef` o un grupo con prefijo.
- No montes dos veces la misma `(método, forma)`: `seal()` falla.
- No pongas `:params` en el prefijo; el fallback 404 los matchea como string.
- No busques `.render` en `RouteDef`: todavía no existe. Para una excepción
  de formato, usá un subgrupo. El caso por ruta está especificado como
  follow-up en [enhancements/router.md](enhancements/router.md).
- No metas lógica de request en el composition root.

## Assets estáticos

`stratus/assets` es el valor (solo std): declara archivos, los lee al boot,
los hashea y produce la única URL pública. `stratus/http/assets` los sirve:
`Content-Type` por extensión, política de cache y ETag. Un grupo con una GET
por archivo, nunca un handler raíz. Montalo directo
(`.mount(staticRouter(a))`): un prefijo explícito movería las rutas y las
URLs de `url` dejarían de resolver.

```nim
let built = assetsIn("ui-dist/assets")        # el build de Vite, verbatim
let app = stratus(newGraph()).mount(staticRouter(built))
```

| Declaración | URL | Cache |
|---|---|---|
| `assetsOf(dir, names)` | `/assets/site-3f9a1c2b.css` | `immutable` |
| `assetsIn(dir)` | `/assets/app.js` | `no-cache` + ETag |

- `assetsOf` es una lista explícita: un archivo faltante es `Result` Err.
  `assetsIn` es un directorio construido: ausente es un mount vacío (el
  modo dev, donde el bundler sirve), y por eso el mismo binario sirve el
  bundle y Vite sirve en desarrollo.
- Un nombre de asset es relativo y route-safe: `[A-Za-z0-9._-]`, sin
  segmentos vacíos ni `..`. `assetsOf` falla con un nombre inválido;
  `assetsIn` **omite** lo que no cumple y los dotfiles/dot-dirs
  (`.vite/`, `.DS_Store`), así que `icon@2x.png` o un nombre con espacios
  no se publican. Renombrá el archivo; no hay URL-encoding en este módulo.
- `staticRouter(dir)` es un atajo de composición: si el directorio existe
  pero no se puede recorrer, monta vacío. Cuando el error importa, usá
  `assetsIn` y manejá el `Err` explícitamente (como `examples/static-spa`).
- `assetUrl`/`url` son el único productor de la ruta pública; el writer de
  folio y el router no pueden discrepar. Una lista explícita es un contrato;
  un directorio es un modo.
- El ETag es **débil** (`W/"sha256"`): con `Config.compression` el body puede
  recodificarse y un validador fuerte mentiría. `304` conserva ETag y
  Cache-Control.
- `tryAssets(x, a)` es la forma express: si el path cae bajo el prefijo,
  responde el archivo o un `problem+json` 404 y devuelve `true`; si no, la
  request sigue. El adapter de Inertia la usa para su propio build
  (`inertia(ui = "ui-dist/assets")`).
- HEAD cae a la GET cuando no hay una ruta HEAD explícita: el runtime ya
  suprime el body y calcula `Content-Length`.
- Un asset no declarado nunca llega a un handler: cae al 404 del grupo de
  assets. El grupo monta `problemJson`, así que un `.js` faltante no se
  renderiza como página (los paths fuera del prefijo siguen su curso).
- `spaFallback(a)` es la política de una SPA: reescribe un 404 **no
  matcheado** (`x.matched == false`) de un GET/HEAD que acepta HTML con el
  índice declarado. Un 404 que respondió una ruta, un JSON y un chunk
  faltante bajo `skip` (default `/assets/`, el namespace del build)
  conservan su 404. La respuesta reescrita lleva `Vary: Accept`; el 404 que
  queda también, porque la misma URL puede responder el índice. El ejemplo
  compilado es `examples/static-spa/`.
- El CSS que el adapter sirve se linkea desde el shell por defecto (un
  `withRoot` propio tiene que iterar `ctx.styles`): Vite extrae el CSS y el
  shell es el único HTML que existe.
- Los ejemplos compilados son `tests/test_http_assets.nim`,
  `tests/test_inertia_ui.nim` y `examples/static-spa/`.

Cuándo no: no sirvas desde disco por request ni escanees en cada visita;
`assetsIn` lee una vez al boot. Un asset que cambia en caliente es un
reinicio. Para nombres hasheados y resolución de entry/CSS desde un build de
Vite, ver [enhancements/vite-assets.md](enhancements/vite-assets.md).

## Middleware

```nim
func withServerTag(tag: string): Middleware =
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      next(x)
      if x.isAnswered:
        x.pending.setHeader("x-server", tag)
```

- La **factory** es `func` pura y corre en `seal()`; no es `.passive`.
- El `Handler` que devuelve es `{.passive, closure.}` y corre por request.
- `before(h)` es un pre-handler: puede responder y cortar.
- `around(mw)` envuelve antes/después.
- `onResponse(f)` muta `var Response` ya respondida; no responde de nuevo.
- `filter(h)`, `chain(last, mws)` y `terminal(h)` son las piezas de bajo
  nivel que usan `before`/`around`/`onResponse`. No las necesitás para el
  caso normal.

Cuándo no: no marques la factory `.passive`, no hagas I/O en ella y no
respondas desde un `onResponse`.

### Request IDs

```nim
let app = stratus(g)
  .around(requestIdMiddleware())        # X-Request-ID, preserve valid client ids
  .mount("/", routes().get("/x", h))
```

- Genera un UUID v7 (`glyph`) por request. Dentro de un worker los ids son
  estrictamente crecientes; el generador es un `threadvar`, no un global
  compartido.
- Si el header entrante existe y es un UUID canónico, lo reutiliza en
  minúsculas; cualquier otro valor se reemplaza. No se refleja input
  arbitrario.
- Bindea el id en el scope: `requestId(x)` devuelve `""` si el middleware no
  está montado.
- Devuelve el mismo id en el header de la respuesta, también en un 404 y en
  un 500 atrapado por `answer`. Un 413 que `serveConn` responde antes del
  dispatch no lleva id.
- `RequestIdConfig(header: "X-Trace", trustIncoming: false)` cambia el header
  y obliga a generar siempre. El header por defecto es `X-Request-ID`. Con
  `trustIncoming = true` (default) el cliente puede elegir el id; ponelo en
  `false` si el header cruza una frontera no confiable.
- No escribas `X-Request-ID` desde el handler: el middleware es el dueño del
  header y del valor canónico.
- Si el CSPRNG falla, el request sigue sin id; el middleware no inventa un
  valor predecible.

Cuándo no: no uses un UUID como token de sesión, CSRF o reset. No es un
secreto; para eso van los bytes aleatorios de `anchor`/`helm`.

## Serve y Config

```nim
let cfg = defaultConfig(8080'u16)   # bodyLimit 1 MiB, pool chico
run(app, cfg)                       # sella y sirve
# o:
let sealed = app.seal().need()
run(sealed, cfg)
```

| Campo | Default | Cuándo tocarlo |
|---|---|---|
| `port` | el que pases | Siempre |
| `bodyLimit` | 1 MiB | Subir para uploads; bajarlo para APIs pequeñas |
| `headMs`/`requestMs`/`idleMs` | defaults de std/httpserver | Timeouts del despliegue |
| `maxRequests` | default de std | Límite por conexión |
| `serverName` | `""` | Header `Server` |
| `checkTargets` | `true` | Tests con Host raros |
| `compression` | `false` | Texto/JSON grande |
| `poolSize` | `max(2, min(4, cores div 2))` | Medir antes de cambiar; en 1–2 cores usar `1` (ver [one-core.md](enhancements/one-core.md)) |

- Un body mayor que `bodyLimit` se responde **413 antes del dispatch**. No
  llega al handler ni al renderer de Inertia.
- `run(app, cfg)` sella y falla al arrancar si el grafo/rutas están mal.
  `run(sealed, cfg)` es para cuando ya inspeccionaste el `Sealed`.
- `serveConn`/`emit` son la costura con `std/httpserver`; no son API de app.

## Nimony 0.6.5

- Argumentos con nombre en llamadas: `inertia(version = "1")`, no `:`.
- `App` a nivel de módulo cuando un middleware captura un valor.
- Las props de Inertia con valor son templates por la resolución genérica.
- `delay` necesita un proc nombrado, void y no-raising; la costura
  `runStep` incluye `submit(x.resume)`.
- Los panics (bounds check, assert) son fatales; no se convierten en 500.

## Cookies y sesiones

`stratus` no implementa cookies ni sesiones. Los paquetes hermanos son:

- `anchor`: `cookies(x)`, `setCookie(x, ...)`, `deleteCookie`, firmado,
  cifrado y CSRF double-submit.
- `helm`: `withSessions(store, cfg)`, `sessionOf(x)`, TTL, rotación y
  flash.
- `breeze/session_store`: `sqliteSessionStore(db)` y
  `migrateSessions(db)` sobre una `sessions.db` dedicada.

El kernel solo aporta `Headers.getAll`, `x.headerAll` y `Request.peer`.
