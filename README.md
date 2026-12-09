# stratus

Backend para **Nimony 0.6.5**. Sin motor de templates (el shell HTML es un
proc), sin SQL/DB, sin `async`/`await`.
El documento de diseño es [docs/backend-design.md](docs/backend-design.md) (v0.3).

Es **un solo paquete** (`stratus.nimble`). `http` y `serve` son módulos
con una frontera interna; el DI vive en **`vessel`**, el paquete standalone.

## Estado

| Capa | Estado | Qué hay |
|---|---|---|
| `vessel` | ✅ M0 | DI standalone: `Key[T]` opaca, `Singleton`/`Scoped`/`Transient`, `LocalKey[T]` para contexto por request, `child`, `override`, `seal()` con ciclos y claves faltantes |
| `stratus/http` | ✅ M1/M2 | `Response` (bytes/stream; upgrade reservado), `Fault` + `FaultRenderer` (valor), `problemJson` (RFC 9457), `IntoResponse`, `respond(Result)`, `respondJson(Result)`, router con params, `group` + `mount` (prefijos que componen), manifest, middleware/renderer heredados por subárbol y middleware por ruta, request ids v7 (`requestIdMiddleware`); `seal()` detecta ciclos y duplicados por forma |
| `stratus/http/inertia` | ✅ M4 | Servidor Inertia v3: página inicial, `X-Inertia`, 409 de versión, redirects normalizados, partial reloads, shared/once/deferred/merge, scroll y live metadata, historial y páginas de error (`Error` con el status real); sirve su propio build (`ui`) y linkea su CSS |
| `stratus/assets` | ✅ | Archivos declarados: `assetsOf` (lista explícita), `assetsIn` (directorio construido), sha256, naming hashed/verbatim, MIME. Solo std |
| `stratus/http/assets` | ✅ | Serving: `staticRouter`, `tryAssets`, cache por archivo (immutable / no-cache), ETag débil + 304, HEAD (router + lookup), `spaFallback` |
| `stratus/http/view` | ✅ | `View`, `document`/`representation`, `Vary` deduplicado, `nosniff`, `viewFaults` |
| `stratus/serve` | ✅ M1 | `initIoRing` + `initPool` + accept loop + una tarea no-raising por conexión, body limit → 413 |
| `stratus/kit` | ⏸ M3 | H1/H2 ya no bloquean; H5 sigue bloqueando el azúcar de aridad. La composición HTTP vive en `stratus/http` |

Tests: **891 checks unitarios** en 36 archivos + integración real con `curl`
(router, features HTTP e Inertia). El DI tiene **69 checks** en `vessel/tests`.
Benchmarks comparativos en [benchmarks/](benchmarks/) (stratus vs axum, go,
express, elysia y fastapi).
Backlog priorizado en [docs/enhancements/roadmap.md](docs/enhancements/roadmap.md).

## Layout

```
stratus/
  stratus.nimble                   # un solo paquete
  nimony.paths                     # src + ../vessel/src + ../jot/src + ../glyph/src
  src/stratus.nim                  # umbrella: import stratus
  src/stratus/http.nim             # umbrella de la capa
  src/stratus/assets.nim           # valor: declarar/leer/hashear (solo std)
  src/stratus/http/assets.nim      # serving: staticRouter, ETag/304, tryAssets
  src/stratus/http/view.nim        # View + viewFaults
  src/stratus/http/types.nim       # Headers, Response, Fault, IntoResponse
  src/stratus/http/exchange.nim    # Request, Exchange, FaultRenderer, extractores, costura
  src/stratus/http/json.nim        # respondJson + respondJson(Result)
  src/stratus/http/inertia.nim     # Inertia v3: umbrella
  src/stratus/http/inertia/        # request, props, config, page, middleware, faults
  src/stratus/http/router.nim      # Router, App, Sealed, dispatch
  src/stratus/http/requestid.nim   # requestIdMiddleware: glyph v7 ids
  src/stratus/serve.nim            # adapter a std/httpserver + runtime
  tests/  test_*.nim, integration.sh, inertia_integration.sh,
          http_features_integration.sh
  ci/     check_nif_closure.sh, check_middleware_purity.sh,
          check_kernel_independence.sh, check_examples.sh, check.sh
  examples/hello/main.nim
  examples/http-features/main.nim
  examples/static-spa/            # SPA: build + fallback al índice
  examples/inertia/{hello,styled,app,live,session}/
  examples/inertia/ui/             # Solid 2 + drift
  docs/backend-design.md
  docs/composition.md
  docs/http-reference.md
  docs/inertia.md
  docs/inertia-error-handling.md
  docs/enhancements/

vessel/                            # paquete hermano: DI standalone
  src/vessel.nim
  tests/

anchor/                            # paquete hermano: cookies
helm/                              # paquete hermano: sesiones
glyph/                             # paquete hermano: UUID v4/v7
```

## Ecosistema

Dependencias (`A -> B` significa que A depende de B):

```
stratus -> vessel + jot + glyph
anchor  -> stratus + vessel
helm    -> anchor + stratus + vessel
siphon  -> std
tide    -> std/result
breeze  -> vessel + stratus + siphon + tide + anchor + helm
```

`vessel` es una hoja sin HTTP. `jot` es una hoja de JSON sobre
`std/json`. `glyph` es una hoja de UUIDs RFC 9562 (v4/v7); `stratus` la usa
para los request ids. `stratus` depende de las tres. `anchor` (cookies) y `helm`
(sesiones) son paquetes aparte: dependen de `stratus`/vessel pero el kernel
no los importa. `siphon` sigue siendo una hoja. `tide` es una hoja de
`std/result`. `breeze` es el único que conoce a los tres y usa tide para la
composición de `Result`; también aporta el store SQLite de sesiones.

## Cookies y sesiones

- `anchor`: cookies, firmado/cifrado y CSRF double-submit.
- `helm`: sesiones server-side, `SessionStore`, `withSessions`,
  `sessionOf`, TTL y rotación.
- `breeze/session_store`: adapter SQLite para `helm` (`sessions.db`,
  WAL, lock).
- `stratus` solo aporta hooks: `Headers.getAll`, `x.headerAll`,
  `Request.peer` y el merge de cabeceras de `pending` en `respond`.

Ver `../anchor/README.md` y `../helm/README.md`.

## Requisitos

Nimony 0.6.5 en el `PATH` (`nimony --version`).

Los paquetes `vessel` y `jot` viven en `../vessel` y `../jot`; `anchor`
(cookies) y `helm` (sesiones) en `../anchor` y `../helm`. `loam` vive en
`../loam` y lo usan **solo los ejemplos** para leer `.env`, con
`-p:../loam/src`; el kernel no lo importa ni lo requiere `stratus.nimble`.
`nimony.paths` resuelve el resto. Para correr los tests con otro toolchain
usá `NIMONY=/ruta/bin/nimony ./ci/check.sh`.

## Quick start

```sh
cd stratus
mkdir -p bin
# opcional: cp examples/hello/.env.example examples/hello/.env
nimony c -p:../loam/src -o:bin/stratus-hello examples/hello/main.nim
./bin/stratus-hello

# en otra terminal
curl -i localhost:8080/api/health
curl -i localhost:8080/api/users/7
curl -i localhost:8080/api/nope
```

Sin `-o`, `nimony c` deja el binario en
`nimcache/c/<hash>/main`, no al lado del fuente. `-r` lo ejecuta pero no
cambia esa ruta.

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

try:
  main()
except:
  echo "server failed"
```

Para ver las piezas que no cubre Inertia (`stream`, `empty`, `withHeader`,
`IntoResponse` propio, `FaultRenderer` custom, `manifest`, verbos
`PUT/PATCH/DELETE`, `Config` custom y `run(sealed, cfg)`), compilá
`examples/http-features/main.nim` y seguí los `curl` del encabezado.

El ejemplo instala el logger con `addHandler(logger)`; `newConsoleLogger`
solo lo construye. Los handlers de `std/logging` son thread-local, así que
cada worker tendría que registrar el suyo si querés logging desde handlers.

## API

La referencia completa, con las reglas de “cuándo / cómo / dónde / cuándo no”,
está en [docs/http-reference.md](docs/http-reference.md). Acá van los
fragmentos del camino feliz.

### DI (vessel)

```nim
import std/result
import vessel

let g = newGraph()
let kClock = g.value(Singleton, "clock", makeClock())
let kUsers = g.provide(Scoped, "users", proc (r: Resolver): Result[UserService, DepError] =
  ok[UserService, DepError](UserService(clock: r.need(kClock))))

let r = resolver(g).child()      # scope de request
let svc = r.need(kUsers)         # fallar acá es bug de wiring
discard seal(g)                  # construye singletons y valida ahora, no a las 3am
```

### Handler

```nim
proc getUser(x: Exchange) {.passive.} =
  let id = x.get(Path[int](name: "id"))
  if id <= 0:
    x.fail(invalid("id", "must be positive"))
  else:
    x.respond(json("{\"id\":" & $id & "}"))
```

`Handler = proc (x: Exchange) {.passive, closure.}`. Devuelve `void`: la
respuesta se escribe en el exchange. Es la consecuencia directa de H3.

### Middleware

Un middleware es una **fábrica pura** que recibe el siguiente `Handler` y
devuelve otro. No suspende: se ejecuta en `seal()`, una sola vez. El
`Handler` que devuelve sí suspende y corre por request.

```nim
type Middleware* = proc (next: Handler): Handler {.closure, noSideEffect.}

func withServerTag(): Middleware =
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      next(x)
      x.pending.setHeader("x-stratus", "demo")
```

El `noSideEffect` no es decorativo: una fábrica que hace `echo`, toca el
mundo o llama un proc passive **no compila**. El handler que devuelve puede
hacer todo eso. `ci/check_middleware_purity.sh` verifica los tres casos.

### Grupos

Un grupo es un `Router` con prefijo; `mount` lo adjunta. **Es la forma
recomendada para organizar una app**: el módulo declara su prefijo una vez y
comparte middleware y renderer con todo el subárbol.

```nim
let api = group("/api")
  .render(problemJson())
  .around(requireApiKey())
  .get("/health", health)
  .get("/users", listUsers)
  .mount(group("/v1").get("/health", health))

let app = stratus(g)
  .around(requestIdMiddleware())        # Middleware: id por request
  .around(withServerTag())
  .mount(api)
```

El prefijo se compone en `seal()`; `dispatch` y el trie no saben que hay
grupos. `mount("/otro", api)` compone `/otro` + `api.prefix`. Los prefijos
son estáticos: un `:param` va en la ruta, no en el grupo. Un 404 bajo
`/api` corre el middleware y el renderer de ese subárbol; el fallback raíz es
de la app.

### Formas de montaje

Dentro de un grupo, cada ruta elige dónde corre el middleware; el grupo aporta
el nivel de subárbol:

```nim
let api = group("/api")
  .around(withServerTag())              # Middleware: envuelve todo el grupo
  .before(auth)                         # Handler: corre antes, puede cortar
  .onResponse(addRequestId())           # ResponseFilter: post-proceso
  .get("/users", listUsers)
  .get("/admin")
    .before(auth)                       # por ruta
    .onResponse(addCacheHeaders())
    .handle(admin)

let app = stratus(g).mount(api)

# También: routes().get("/x").around(mw).handle(h)
```

`mount("/api", routes()...)` sin `group` sigue funcionando, pero es la forma
de bajo nivel: no tiene nombre ni se puede reutilizar o anidar. Usá un grupo
siempre que el prefijo agrupe más de una ruta. No uses `mount("/", ...)` solo
para dar middleware; poné el `around`/`before` en la app o en el grupo.

Las cuatro keywords no se mezclan: `before` recibe `Handler`, `around`
recibe `Middleware`, `onResponse` recibe `ResponseFilter` y `render`
recibe `FaultRenderer`.

`filter(h)` adapta un pre-handler; `onResponse(f)` recibe
`var Response` (no se puede copiar: `bkStream` es move-only). El terminal
de una ruta matcheada también pasa por los post-filtros, así que un 404 de
handler se ve como cualquier respuesta.

`requestIdMiddleware()` (en `stratus/http/requestid`) genera un UUID v7 por
request, reutiliza el `X-Request-ID` entrante si es un UUID válido, lo
normaliza, lo bindea en el scope y lo devuelve en la respuesta. El handler lo
lee con `requestId(x)`. Un 404 y un 500 atrapado por `answer` también llevan
id; un 413 anterior al dispatch no, porque todavía no hay `Exchange`.

### Resultados en el borde

El handler puede terminar con un `Result`; el `Exchange` interpreta el
`Ok`/`Err`:

```nim
proc getUser(x: Exchange) {.passive.} =
  x.respond(ok[int, Fault](42))

proc miss(x: Exchange) {.passive.} =
  x.respond(err[int, Fault](notFound("user")))
```

`respondJson(Result[T, Fault])` hace lo mismo con JSON. La política
`DbError -> Fault` vive en Breeze, no acá.

### Fault

`Fault` dice qué pasó; no tiene status ni cuerpo. La representación se elige
montando:

```nim
let api = group("/api")
  .render(problemJson())
  .get("/users", listUsers)
let internal = group("/internal")
  .render(faultText())
  .get("/health", health)
let app = stratus(g).mount(api).mount(internal)
```

Mismo `Fault`, dos formatos, cero ramas por estilo en el kernel.
`FaultRenderer` es un valor (`ref object`) con `render`; un renderer
configurable captura su configuración sin depender de un alias closure.
`problemJson` y `faultText` ocultan el `detail` de un `Internal`
(500): el trace de `internal(...)` es para el log, no para el body.

### Inertia

El servidor Inertia v3 vive en `stratus/http/inertia` y se acopla con
`drift`. La guía completa es [docs/inertia.md](docs/inertia.md).

```nim
let sharedProps = @[
  shared("auth", proc (x: Exchange; b: JsonBuilder) {.closure.} =
    b.put(%*{"user": "ada"}))]

proc users(x: Exchange) {.passive.} =
  let p = page("Users/Index")
    .put("users", users)
    .deferred("stats", statsWriter)
  x.respond(p)

let web = group("")          # root group, no prefix
  .get("/users", users)

let app = stratus(g)
  .around(inertiaMiddleware(inertia(version = "1", title = "Nimony × drift",
                                   shared = sharedProps)))
  .mount(web)
```

El middleware bindea el adapter en el scope de la request y monta el
handshake de versión y el `Vary`. `x.respond(p)` elige HTML
(navegación) o JSON (visita Inertia) con el mismo page object;
`respondPage(p)` queda como alias y `respondPage(x, ia, p)` como forma
pura para tests.

Un `Fault` bajo el middleware se renderiza como el componente `Error` con el
status real (404/403/500), así que el cliente no abre su modal de diagnóstico;
un 500 oculta el detalle. `inertiaFaults(ia)` es el renderer, se arma una vez
al sellar y no pisa un `.render(...)` explícito de un subárbol API
(`rendererSet`). Los ejemplos están en
`examples/inertia/{hello,styled,app,live,session}` y la UI (Solid 2 + drift)
en `examples/inertia/ui`; la guía de errores es
[docs/inertia-error-handling.md](docs/inertia-error-handling.md). Live props
usa `pulse` y sesiones usa `helm`; la guía completa sigue en
[docs/inertia.md](docs/inertia.md).

## La costura

```nim
type Handler = proc (x: Exchange) {.passive, closure.}

proc runStep(h: Handler; x: Exchange) {.passive.} =
  h(x)
  submit(x.resume)          # despierta al lane que hizo suspend()

proc call*(h: Handler; x: Exchange) {.passive.} =
  x.resume = delay()
  submit(delay(runStep(h, x)), x.lane)
  suspend()
```

Tres restricciones de 0.6.5 que la forma respeta:

1. `delay` necesita una llamada directa a un proc **nombrado**.
2. El callee devuelve `void`; el resultado va por el `Exchange`.
3. El callee no puede ser `.raises.`; la tarea de conexión envuelve en `try/except`.

## Restricciones del compilador (H1–H7)

Están documentadas con repros en [docs/backend-design.md](docs/backend-design.md).
El código las rodea; no las esconde.

| ID | Restricción | Estado en 0.6.5 y cómo lo trata stratus |
|---|---|---|
| H1 | Un `{.passive, closure.}` que llama a un parámetro closure rompía los 3 backends | **Resuelto** por `#3320`. `Middleware = proc (next: Handler): Handler {.closure, noSideEffect.}` y `chain`/composición en `seal()` |
| H2 | Un impl `.passive` no satisface un `concept` | **Resuelto/verificado**; `kit` queda opcional por H5, no por H2 |
| H3 | `delay` rechaza llamadas indirectas, retorno de valor y `.raises.` | Sigue vigente; `runStep` nombrado, void, no-raising |
| H4 | `case e of Box[T]` no estrecha; `ok(v)` no siempre infiere `E` | Sigue vigente; `cast[Box[T]]` + `ok[T,E](v)` |
| H5 | Un template no puede llamar un parámetro `untyped` dentro de un proc literal | Sigue vigente; bloquea el azúcar de aridad de M3 |
| H6 | Un alias de proc `{.closure.}` se bajaba como nimcall en temporales passive | **Resuelto**; `FaultRenderer` es un valor `ref object` con `render`, así que captura config sin alias |
| H7 | `T(@[])` para un alias de `seq` dispara un bug de `isTrivial` | Sigue vigente; `newSeq[Header]()` en los constructores |

## Tests y CI

```sh
cd stratus
./ci/check.sh              # nif-closure + pureza + independencia + unit + integración
./tests/integration.sh     # compila el ejemplo, levanta el server, curl
./tests/inertia_integration.sh
./tests/http_features_integration.sh
```

Los tests de HTTP están granularizados por área: `test_headers`,
`test_response`, `test_fault`, `test_into_response`, `test_result_response`,
`test_exchange_*`, `test_router_*` (match, mount, fallback, manifest,
middleware, route middleware, seal errors, trie), `test_middleware_chain`,
`test_renderer_closure`, `test_seam`, `test_acceptance_router` y los
`test_inertia_*` (request, props, render, page, middleware, errors).
La referencia de API y reglas de uso está en
[docs/http-reference.md](docs/http-reference.md). La guía de composición del
stack vive en [docs/composition.md](docs/composition.md). El DI vive en
`../vessel/tests`. El harness es `tests/harness.nim`.

- `check_nif_closure.sh`: compila un probe que solo importa `vessel` y lee
  el `--depfile` del compilador; falla si la clausura toca `http`/`serve`,
  `siphon` o `breeze`.
- `check_middleware_purity.sh`: compila fábricas puras e impuras; falla si una
  fábrica con side effects o con una llamada passive llega a `Middleware`.
- `check_kernel_independence.sh`: compila `types + exchange + router` con
  solo `src` + `vessel`; falla si el kernel importa Inertia o jot.

## Desviaciones respecto de v0.2

- **Router:** trie por segmentos para `dispatch` (hijos estáticos
  ordenados con búsqueda binaria + un `:param` por nodo). La interfaz
  (`Route`, `Sealed`, manifest) no cambió.
- **Grupos:** un grupo es un `Router` con `prefix`; `group(p)` construye y
  `mount` adjunta. Los prefijos se normalizan al construir/montar y se
  componen en `seal()`; middleware y renderer se heredan por subárbol.
  `seal()` rechaza ciclos, `:params` en prefijos y rutas de la misma forma
  con distinto nombre de param.
- **Middleware:** composición around en `seal()`, `onResponse` por subárbol y
  middleware por ruta. Las fábricas son puras (`{.closure, noSideEffect.}`).
- **`FaultRenderer`:** es un valor `ref object` con `render`, no un alias de
  proc. Captura configuración sin H6 y sin carreras de representación.
- **`LaneLocal`:** eliminado del DI. Un lane será un scope de larga vida en
  `stratus` cuando M3 lo necesite; el kernel no conoce threads.
- **Deadlines:** se guardan en el `Exchange` y el listener aplica
  `requestMs`; no hay aún `earlier` por ruta.
- **Upgrade:** responde 101; todavía no entrega los streams de
  `takeStreams()` al handler.
- **Body:** se lee eager con límite; pasado el límite → 413 y cierre.

## pnak.nif

No hay lockfile porque no hay dependencias externas todavía: `vessel`,
`stratus`, `siphon` y `breeze` usan `nimony.paths` para los paquetes
locales. Cuando aparezca la primera dependencia externa, `pnak pin` genera
`pnak.nif`; no se fabrica a mano.
