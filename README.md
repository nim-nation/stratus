# stratus

Backend para **Nimony 0.6.4**. Sin templates, sin SQL/DB, sin `async`/`await`.
El documento de diseño es [docs/backend-design.md](docs/backend-design.md) (v0.2).

Es **un solo paquete** (`stratus.nimble`). `http` y `serve` son módulos
con una frontera interna; `stratus/dep` es un shim de compatibilidad sobre
**`vessel`**, el paquete DI standalone.

## Estado

| Capa | Estado | Qué hay |
|---|---|---|
| `vessel` | ✅ M0 | DI standalone: `Key[T]` opaca, `Singleton`/`Scoped`/`Transient`, `child`, `override`, `seal()` con ciclos y claves faltantes |
| `stratus/dep` | ✅ | Shim de compatibilidad: reexporta `vessel`; se elimina en 1.0 |
| `stratus/http` | ✅ M1/M2 | `Response` (bytes/stream/upgrade), `Fault` + `FaultRenderer`, `problemJson` (RFC 9457), `IntoResponse`, `respond(Result)`, `respondJson(Result)`, router con params, `mount`, manifest, renderer por subárbol |
| `stratus/serve` | ✅ M1 | `initIoRing` + `initPool` + accept loop + una tarea no-raising por conexión, body limit → 413 |
| `stratus/kit` | ⏸ M3 | Bloqueado por H1/H2 (ver abajo): 0.6.4 no permite componer closures passive genéricas |

Tests: **152 checks unitarios** en 14 archivos + integración real con `curl`.
El DI tiene **54 checks** en `vessel/tests`.
Benchmarks comparativos en [benchmarks/](benchmarks/) (stratus vs axum, go,
express, elysia y fastapi).

## Layout

```
stratus/
  stratus.nimble                   # un solo paquete
  nimony.paths                     # src + ../vessel/src
  src/stratus.nim                  # umbrella: import stratus
  src/stratus/dep.nim              # shim de compatibilidad -> vessel
  src/stratus/http.nim             # umbrella de la capa
  src/stratus/http/types.nim       # Headers, Response, Fault, IntoResponse
  src/stratus/http/exchange.nim    # Request, Exchange, extractores, costura
  src/stratus/http/json.nim        # respondJson + respondJson(Result)
  src/stratus/http/router.nim      # Router, App, Sealed, dispatch
  src/stratus/serve.nim            # adapter a std/httpserver + runtime
  tests/  test_*.nim, integration.sh
  ci/     check_nif_closure.sh, check.sh
  examples/hello/main.nim
  docs/backend-design.md
  docs/composition.md

vessel/                            # paquete hermano: DI standalone
  src/vessel.nim
  tests/
```

## Ecosistema

```
vessel (DI) -> stratus (HTTP + runtime)
siphon (SQL) ---------------^
tide (Result) --------------^ (app/handlers)
breeze (policy) -> vessel + stratus + siphon + tide
```

`vessel` es una hoja sin HTTP. `stratus` depende de él. `siphon` sigue
siendo una hoja. `tide` es una hoja de `std/result`. `breeze` es el único
que conoce a los tres y usa tide para la composición de `Result`.

## Requisitos

Nimony 0.6.4 en el `PATH`:

```sh
export PATH="$HOME/Scripts/nimony/bin:$PATH"
nimony --version   # 0.6.4
```

El paquete `vessel` vive en `../vessel`; `nimony.paths` lo resuelve.

## Quick start

```sh
cd stratus
nimony c -r examples/hello/main.nim
curl -i localhost:8080/api/health
curl -i localhost:8080/api/users/7
curl -i localhost:8080/api/nope
```

```nim
import std/syncio
import vessel
import stratus/http
import stratus/serve

proc health(x: Exchange) {.passive.} =
  x.respond(text("ok"))

proc main() {.passive, raises.} =
  let g = newGraph()
  let app = stratus(g)
    .mount("/api", routes()
      .use(problemJson())
      .get("/health", health))
  run(app, defaultConfig(8080'u16))

try:
  main()
except:
  echo "server failed"
```

## API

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
let app = stratus(g)
  .mount("/api", routes().use(problemJson()).get("/users", listUsers))
  .mount("/internal", routes().use(faultText()).get("/health", health))
```

Mismo `Fault`, dos formatos, cero ramas por estilo en el kernel.

## La costura

```nim
type Handler = proc (x: Exchange) {.passive, closure.}

proc runStep(h: Handler; x: Exchange) {.passive.} = h(x)

proc call*(h: Handler; x: Exchange) {.passive.} =
  x.resume = delay()
  submit(delay(runStep(h, x)), x.lane)
  suspend()
```

Tres restricciones de 0.6.4 que la forma respeta:

1. `delay` necesita una llamada directa a un proc **nombrado**.
2. El callee devuelve `void`; el resultado va por el `Exchange`.
3. El callee no puede ser `.raises.`; la tarea de conexión envuelve en `try/except`.

## Restricciones del compilador (H1–H7)

Están documentadas con repros en [docs/backend-design.md](docs/backend-design.md).
El código las rodea; no las esconde.

| ID | Restricción | Cómo la rodea stratus |
|---|---|---|
| H1 | Un `{.passive, closure.}` que llama a un parámetro closure rompe los 3 backends | Sin combinadores genéricos; `seq[Handler]` + entry points nombrados |
| H2 | Un impl `.passive` no satisface un `concept` | No hay `Service[I,O]`; la composición es monomórfica |
| H3 | `delay` rechaza llamadas indirectas, retorno de valor y `.raises.` | `runStep` nombrado, void, no-raising |
| H4 | `case e of Box[T]` no estrecha; `ok(v)` no siempre infiere `E` | `cast[Box[T]]` + `ok[T,E](v)` |
| H5 | Un template no puede llamar un parámetro `untyped` dentro de un proc literal | Azúcar multi-parámetro diferido a M3 (plugin / templates tipados) |
| H6 | Un alias de proc `{.closure.}` se baja como nimcall en temporales de un proc passive | `FaultRenderer` es nimcall (renderers puros, sin captura) |
| H7 | `T(@[])` para un alias de `seq` dispara un bug de `isTrivial` | `newSeq[Header]()` en los constructores |

## Tests y CI

```sh
cd stratus
./ci/check.sh              # nif-closure + todos los unit tests
./tests/integration.sh     # compila el ejemplo, levanta el server, curl
```

Los tests de HTTP están granularizados por área: `test_headers`,
`test_response`, `test_fault`, `test_into_response`, `test_result_response`,
`test_exchange_*`, `test_router_*`, `test_seam` y `test_acceptance_router`.
La guía de composición del stack vive en [docs/composition.md](docs/composition.md). El DI vive en
`../vessel/tests`; `test_dep_compat` verifica que `stratus/dep` reexporta
exactamente los mismos tipos de `vessel`. El harness es `tests/harness.nim`.

- `check_nif_closure.sh`: compila un probe que solo importa `stratus/dep`
  (el shim sobre `vessel`) y lee el `--depfile` del compilador; falla si la
  clausura toca `http`/`serve`, `siphon` o `breeze`.

## Desviaciones respecto de v0.2

- **Router:** scan lineal por segmentos, no trie. La interfaz (`Route`,
  `Sealed`, manifest) es la misma; el trie es una optimización drop-in.
- **Middleware:** pre-handler (puede responder y cortar). No hay post-proceso
  envolviendo la respuesta porque el `Chain`/`Outcome` genérico es H1.
- **`FaultRenderer`:** nimcall, no closure (H6). Un renderer con configuración
  puede ser un `ref object` con método `render` cuando haga falta.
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
