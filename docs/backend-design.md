# stratus — Plan de diseño del backend

**Versión:** 0.3 (revalidada contra 0.6.5)
**Fecha:** 2026-12-04
**Reemplaza a:** v0.1 en todo lo que difiera. La v0.1 queda como registro de intención; este documento es el contrato con el compilador.
**Alcance:** SOLO backend. Sin templates, sin SQL/DB.
**Lenguaje:** Nimony **0.6.5**, el que está en PATH (`~/Scripts/nimony`). Nada de Nim 2.
**Estado:** spikes 1–6 corridos y decididos (§8). Revalidado contra 0.6.5: H1/H2/H6 quedaron resueltos; H3/H5 siguen vigentes. El middleware around y `onResponse` ya están en `stratus/http`.

> **Vigencia:** este documento es el plan de diseño v0.3 y conserva snippets
> históricos. La API vigente y los ejemplos de uso están en
> [../README.md](../README.md) y [http-reference.md](http-reference.md).
> Si un snippet difiere del código, manda el código. En particular, el
> `FaultRenderer` recibe el `Exchange`, `run` recibe `(sealed, cfg)` y
> `Body.limit` todavía no se aplica.

> **Nota de implementación:** el kernel de inyección vive en el paquete
> **`vessel`**; `stratus/dep` fue eliminado. El diseño, las restricciones
> H1–H7 y las reglas de dependencia no cambian.

---

## 0. Resumen de cambios respecto de v0.1

| Área | v0.1 | v0.2 | Motivo |
|---|---|---|---|
| `Handler` | `proc (x): Response` | `proc (x) {.passive, closure.}` (void) | `delay` no captura valores de retorno (H3) |
| Costura | `delay(run(h,x))` genérico | wrapper **nombrado**, void, no-raising | `delay` rechaza llamadas indirectas y `.raises.` (H3) |
| `kit` | concept `Service[I,O]` + `>>` | composición en `http`; `kit` opcional en M3 | H1/H2 resueltos; H5 todavía bloquea el azúcar de aridad |
| Router | tabla de handlers | handlers y closures directos; composición en `seal()` | H1 resuelto (`#3320`): el campo closure acepta el proc passive |
| DI storage | `of Box[T]` | `cast[Box[T]]` + `Key` opaca | `case of` no estrecha; el cast es más barato (H4) |
| `Result` | `ok(v)` | `ok[T,E](v)` donde haga falta | inferencia incompleta (H4) |
| Azúcar multi-parámetro | plugin “pequeño” opcional | plugin / templates tipados, **M3** | templates no llaman untyped dentro de un proc literal (H5) |
| `serve` | `submit(delay(serveConn(c)), -1)` | tarea no-raising con `try/except` | `delay` rechaza `.raises.` (H3) |

---

## 1. Referencias

### Toolchain verificado

| Fuente | Rol |
|---|---|
| `nimony --version` → `0.6.5 [macosx; arm64]` | La única versión contra la que se diseña |
| `lib/std/httpserver.nim` | API real: `listenHttp`/`accept`/`next`/`respond`/`beginStream`/`write`/`finish`/`takeStreams`; campos públicos de `HttpServer` |
| `lib/std/http/httpmsg.nim` | `HttpTags` (`newHttpTags`/`registerHeader`), `MaxHttpTags = 511`, `TagId`, métodos |
| `lib/std/threadpool.nim` | `initPool`/`submit`/`isPoolWorker`/`threadIdx` (threadvar, 0 en threads ajenos) |
| `lib/std/parklocks.nim` | Mutex que **parquea la tarea**, no el thread. Existe en 0.6.5 |
| `lib/std/ioring.nim` + `ioring/core/types.nim` | `Deadline`, `never`, `earlier`, `afterMs`, `millisUntil` |
| `lib/std/streamio.nim` | `Reader`/`Writer` move-only: `=copy` y `=dup` son `{.error.}` |
| `lib/std/result.nim` | `Result[T,E]` sobre sum types nativos |
| `doc/passive_procs.md` (repo) | `delay`/`suspend`/`advance`/`spawn`; afinidad de `delay()`; regla de `sink` |
| `pnak` | Paquetes: manifiesto `.nimk` (el `.nimble` se renderiza para pnak) + `nimony.paths` + `pnak.nif` (lockfile, cuando exista) |

### Inspiración declarada

- **Express** → composabilidad y ecosistema.
- **axum** → extractors y layers tipadas.
- **Elysia** → hooks tipados.
- **jazzy** → ambición de DX.

Rechazado de todos: el contexto mutable compartido (`req.locals`), el color async, las batteries-included en el kernel.

---

## 2. Fundamentos: qué da Nimony y qué obliga

| Hecho verificado en 0.6.5 | Consecuencia |
|---|---|
| `std/httpserver` existe y `next()` ya resuelve 400/408/431, `Host`, keep-alive, drenaje y, si un handler no respondió, **manda 500 y cierra** | No se escribe servidor HTTP. La “respuesta exactamente una” viene gratis a nivel conexión |
| `accept` devuelve `isClosed` como señal de shutdown | El loop de accept no necesita condición extra |
| `.passive` + `delay()`/`suspend()`/`advance()` | Cero function coloring |
| `{.passive, closure.}` **existe** (spike 1 ✅) | Los handlers pueden ser valores, con límites (§8) |
| `concept` + `typedesc[Self]` funciona (spike 5 ✅) | `FromRequest` es viable tal como estaba |
| Un `proc` `.passive` **no satisface** un `concept` (spike 3 ❌) | No hay abstracción genérica sobre callables que suspenden |
| Genérico sin constraint falla (binding eager) | Todo genérico necesita concept… que no puede expresar pasividad |
| `of Box[T]` funciona como **expresión**, no en `case` (spike 4 ⚠️) | El DI usa `cast` tipado por la opacidad de `Key` |
| `Reader` es move-only y vive en un sum type | `Response.body = Stream: Reader` es válido |
| `HttpTags` es `ref object`, tope 511, **sin `seal()`** | El `seal()` es del framework, no de std |
| Lanes: `threadIdx` vale 0 en threads ajenos | `isPoolWorker()` antes de indexar |
| Sin orphan rule | El glue puede vivir en la app |

---

## 3. Tesis

Nombre: **stratus**. Paquete `stratus` (módulos `stratus/http` y `stratus/serve`) sobre el paquete **`vessel`** (DI). `stratus/kit` queda **opcional** (M3): H1/H2 ya no lo bloquean, pero H5 todavía bloquea el azúcar de aridad que lo justificaba.

1. **El núcleo no sabe HTTP.** El DI compila sin red.
2. **Todo lo que puede ser un valor, es un valor.** Request, Response, Fault. Handlers testeables sin socket.
3. **Errores esperados = sum types; bugs/IO = excepciones `.raises.`.** Nunca excepciones para control de flujo HTTP.
4. **Nada se parquea sin deadline.** Absolutas; `earlier` solo aprieta. El budget se hereda por scope.
5. **La magia se paga en un solo lugar.** La costura (§5): ~15 líneas, con tres restricciones que el compilador impone y que se respetan, no se esquivan.
6. **Sin ramas por estilo de despliegue.** El kernel branchea sobre hechos de protocolo o capacidad; jamás sobre “qué clase de app es”.
7. **El compilador manda.** Donde 0.6.5 no llega (H3, H5), el diseño **rodea**; no se fuerza con casts, macros ni capas que el compilador no puede chequear. Donde ya llega (H1, H2, H6), se simplifica y se borra el rodeo.

### Reglas de dependencia

- **Las hojas no conocen a nadie.** Ningún paquete independiente nombra tipos de stratus en su API pública; solo std y tipos propios.
- **El chequeo barato es el manifiesto:** el `requires` de una hoja (`<pkg>.nimk`, y el `.nimble` renderizado) tiene cero entradas `stratus*`. El chequeo profundo es la clausura de imports vía NIF.
- **El glue vive arriba, nunca en la hoja** (app / bundle / paquete de integración).
- **No hay paquete de vocabulario propio.** std ya es el vocabulario.
- **Dirección del DI:** los paquetes independientes no consumen el DI; el DI (o el bundle/app) consume los paquetes. Los providers los escribe quien compone.

---

## 4. Arquitectura

`@
vessel         ← DI: Key[T], Provider, Scope, Resolver, Result. Sin HTTP.
stratus/http   ← Exchange, Response, Fault, IntoResponse, extractors, router, composición.
stratus/serve  ← initIoRing + initPool + accept loop + lanes + shutdown.
(stratus/kit)  ← opcional, M3: solo si el plugin genera cadenas monomorfizadas.
`@

Cada capa es un paquete independiente (manifiesto `.nimk`; `.nimble` renderizado para pnak). El bundle (si existe) está arriba de todo y nadie puede depender de él.

### 4.1 `vessel` — el kernel de inyección

Sin cambios de forma respecto de v0.1. Cambia el almacenamiento.

`@nim
type
  Lifetime* = enum
    Singleton, Scoped, Transient

  Key*[T] = object
    idx: int         # privado ⇒ infalsificable: solo nace de provide()
    life: Lifetime

  DepError* = object
    case kind*: DepErrorKind
    of Missing:  key*: string; neededBy*: string
    of Cycle:    path*: seq[string]
    of Failed:   detail*: string
    of Expired:  discard

  Entry = ref object of RootObj
  Box[T] = ref object of Entry
    v: T

  Resolver* = ref object      # vista, no var Scope: respeta el aliasing
    entries: seq[Entry]
`@

- **Recuperación con `cast[Box[T]]`**, no con `of`. La seguridad viene de que `Key[T].idx` es privado y solo lo produce `provide[T]`: el índice y el tipo están casados por construcción. Cero comprobaciones por resolve.
- `get` construye el `Result` explícito: `ok[T, DepError](v)`. La inferencia de `E` no es confiable.
- `seal()` valida ciclos, claves faltantes y requisitos de `mount`. Falla al arrancar, no a las 3am.
- `override` para tests; `child` para scope; teardown por destructor con `defer`.
- Recursos únicos: providers move-only con `owned`/`sink owned`.
- **Headless:** CLI, workers y tests usan el grafo sin HTTP.

### 4.2 Composición — middleware y por qué `kit` sigue opcional

H1/H2 quedaron resueltos en 0.6.5: una closure passive puede llamar a otra closure passive, y un `concept` con `run` passive se satisface. Eso es exactamente lo que necesitaba el middleware around. La composición vive en `stratus/http`, no en `kit`:

`@nim
type
  Handler* = proc (x: Exchange) {.passive, closure.}
  Middleware* = proc (next: Handler): Handler {.closure, noSideEffect.}

func chain*(last: Handler; mws: seq[Middleware]): Handler =
  result = last
  var i = mws.len - 1
  while i >= 0:
    result = mws[i](result)
    dec i
`@

La fábrica es **pura** (`func`, `noSideEffect`): corre en `seal()`, no por request. El `Handler` que devuelve es passive y puede llamar `next`. Una fábrica que hace side effects o llama un proc passive no compila (`ci/check_middleware_purity.sh`); esa es la garantía, no una convención.

`stratus/kit` vuelve en M3 **solo** si aparece un consumidor que necesite otra cosa (el azúcar de aridad sigue bloqueado por H5). No se finge una abstracción que el compilador no sostiene.

### 4.3 `stratus/http`

#### Response es un valor; el streaming es un `Reader`

`@nim
type
  Response* = object
    status*: int = 200
    headers*: Headers
    case body*
    of Empty:   discard
    of Bytes:   data*: string
    of Stream:  src*: Reader      # std/streamio
    of Upgrade: proto*: string    # takeStreams()
`@

Un middleware que transforma cuerpos envuelve un `Reader`. Composición pura, sin hooks.

#### Fault: semántica separada de representación

`@nim
type
  Fault* = object
    case kind*
    of NotFound:        what*: string
    of Unauthenticated: reason*: string
    of Forbidden:       rule*: string
    of Invalid:         field*: string; why*: string
    of Conflict:        detail*: string
    of TooMany:         retryAfterMs*: int
    of Internal:        trace*: string

  FaultRenderer* = ref object                 # valor; config en su closure
    fn: proc (x: Exchange; f: Fault): Response {.closure.}

proc render*(r: FaultRenderer; x: Exchange; f: Fault): Response
func problemJson*(): FaultRenderer    # RFC 9457; default reemplazable
`@

La representación se elige **montando**, no olfateando: `/api` monta `problemJson()`, otro subárbol monta otra cosa. El renderer es un valor (`ref object`) con `render`: captura configuración sin depender de un alias closure y sin H6.

El renderer recibe el `Exchange` para que el formato pueda depender de la request (`Accept`, locale, headers de protocolo). `problemJson` y `faultText` lo ignoran. Por eso `FaultRenderer` vive en `exchange.nim` y no en `types.nim`: necesita el tipo `Exchange`, y el kernel no debe conocer ningún formato en particular. `x.fail(f)` llama `render(x, f)` y cae a un 500 de texto si el renderer falla.

#### IntoResponse

`@nim
type IntoResponse* = concept
  proc intoResponse(v: Self): Response
`@

Puro: valor → Response. Las instancias para tipos ajenos se escriben donde se necesiten (no hay orphan rule).

#### Handlers

`@nim
type Handler* = proc (x: Exchange) {.passive, closure.}

# El handler escribe la respuesta en el exchange.
proc getUser(x: Exchange) {.passive.} =
  let id = x.pathInt("id")
  if id <= 0:
    x.fail(Invalid(field: "id", why: "debe ser positivo"))
  else:
    x.respond(getUserDto(id))
`@

- **`Handler` devuelve void.** Es consecuencia de H3: `delay` no puede capturar un valor de retorno. El `Response` sigue siendo un valor; se produce **dentro** del handler.
- `FromRequest` con `typedesc[Self]` **se mantiene** (spike 5 ✅). En M1 el primitivo es `x.get(Path[int]("id"))`; el azúcar multi-parámetro llega en M3.
- `Body.limit` está reservado y **hoy no se aplica**: el límite efectivo es
  `Config.bodyLimit`, que se aplica en `serve.nim` antes del dispatch. Un
  límite por ruta necesita un extractor que devuelva `Result`, no un getter
  con efectos; ver [http-reference.md](http-reference.md).
- `Header[T]` usa `TagId`: los nombres se registran en `seal()` (tope 511 → error de arranque); en request es comparación de enteros.

#### Router y mount

- Trie por segmentos; métodos por `TagId` (reusa `std/http/httpmsg`).
- La tabla guarda el `Handler` directamente; H1 ya no obliga a envolverlo en un literal.
- La cadena de middleware se compone **una vez en `seal()`** (`chain(terminal(handler), mw)`); `dispatch` llama un solo `entry`.
- Middleware por ruta: `routes().get("/x").around(mw).handle(h)`; sin montar un sub-router en `"/"`.
- Un renderer de fault es un valor `FaultRenderer` con `render`; captura config sin alias closure.
- `app.mount("/prefijo", subApp)`: el sub-app es un valor con sus providers y middlewares; en `seal()` se verifica que los requisitos del hijo los satisface el padre.
- `seal()` produce un **manifest** (rutas + requisitos): docs, listing y tooling son consumidores del manifest.

#### Exchange

`@nim
type
  Exchange* = ref object
    scope*: Scope
    deadline*: Deadline
    lane*: int
    resume*: Continuation
    req*: Request
    pending*: Response
    answered*: bool
`@

`ref object` evita los rechazos de aliasing. Un dueño, prestado a todos.

### 4.4 `stratus/serve`

`@nim
# Diseño original. Las firmas vigentes son:
#   requestOf(conn, tags, cfg.bodyLimit)
#   answer(sealed, x)
#   emit(x, conn, res)
proc serveConn(c: sink HttpConnection) {.passive.} =
  var conn = c
  try:
    while conn.next():
      var x = newExchange(conn)
      dispatch(x)                 # escribe x.pending
      emit(x, conn)
  except:
    discard                       # una conexión no puede propagar errores a nadie

proc main() {.passive, raises.} =
  initIoRing()
  initPool()
  let sealed = app.seal().need()
  var s = listenHttp(8080'u16, sealed.tags)
  while true:
    let c = s.accept()
    if c.isClosed: break
    submit(delay(serveConn(c)), -1)
  s.close()
`@

- **La tarea por conexión es no-raising.** `delay` rechaza callees `.raises.` (H3): el error no tiene quién lo reciba. `try/except` adentro, y la respuesta de error se emite antes de cerrar.
- La config mapea 1:1 a los campos públicos de `HttpServer` (`headMs`, `requestMs`, `idleMs`, `maxRequests`, `serverName`, `checkTargets`, `compression`…).
- **Budgets:** el listener al máximo tolerable; cada ruta aprieta con `earlier`. Un régimen distinto = un listener distinto.
- Shutdown: `s.close()` + drenar; las conexiones entregadas terminan solas.

---

## 5. La costura única

`@nim
type Handler* = proc (x: Exchange) {.passive, closure.}

proc runStep(h: Handler; x: Exchange) {.passive.} =
  h(x)
  submit(x.resume)   # despierta al lane que hizo suspend()

proc call*(h: Handler; x: Exchange) {.passive.} =
  x.resume = delay()
  submit(delay(runStep(h, x)), x.lane)
  suspend()
`@

Verificado end-to-end con `initPool(1)`. Tres restricciones que **no** son negociables en 0.6.5:

1. `delay` necesita una **llamada directa a un proc nombrado**; `delay(h(x))` no compila.
2. El callee debe devolver **void**; el resultado va por el `Exchange`.
3. El callee no puede ser `.raises.`; la tarea envuelve en `try/except`.

`delay()` es thread-affine: el hijo corre en el mismo lane que la conexión. Encaja con “la conexión pertenece a su lane de por vida”.

---

## 6. Ejemplo de extremo a extremo (M1)

`@nim
# Providers: lado app. Las hojas independientes nunca ven el DI.
let (g, kClock) = g.provide(Singleton, makeClock)
let (g, kUsers) = g.provide(Scoped, proc (r: Resolver): Result[UserService, DepError] =
  ok(UserService(clock: r.get(kClock)?)))

proc listUsers(x: Exchange) {.passive.} =
  let u = x.scope.need(kUsers)
  x.respond(UsersDto(users: u.all()))

proc getUser(x: Exchange) {.passive.} =
  let id = x.pathInt("id")
  if id <= 0:
    x.fail(Invalid(field: "id", why: "debe ser positivo"))
  else:
    case x.scope.need(kUsers).find(id)
    of Ok(u): x.respond(UserDto(u))
    of Err:   x.fail(NotFound(what: "user"))

let api = group("/api")
  .render(problemJson())
  .get("/users", listUsers)
  .get("/users/:id", getUser)
let internal = group("/internal")
  .render(faultText())
  .get("/health", health)

let app = stratus(g)
  .around(requestIdMiddleware())
  .mount(api)
  .mount(internal)
  .seal()
`@

Mismo `Fault`, dos representaciones, cero ramas por estilo en el kernel. La forma con extractores (`proc getUser(id: Path[int], u: Dep[UserService])`) es el azúcar de M3.

---

## 7. Tests de aceptación

1. **Independencia de hojas (build test):** una hoja + `std/httpserver`, sin stratus, compila y sirve.
2. **Manifiesto limpio:** ningún `requires` de una hoja (`.nimk` / `.nimble` renderizado) empieza con `stratus`.
3. **Clausura NIF:** un tool lee el grafo y falla si la clausura de una hoja contiene `stratus/http` o el bundle.
4. **Doble montaje:** `/api` + `/internal`, mismo grafo, mismo `seal()`, mismo `Fault` → dos representaciones.
5. **Fake en tests** vía `override` sin tocar handlers.
6. **Clave faltante = error de arranque**, nunca 500 en runtime.
7. **Manifest consumible:** listing de rutas desde `seal()`.
8. **Regresión H1:** un test que compone closures passive (middleware around); falla si el compilador retrocede.
9. **Tarea no-raising:** un handler que lanza no tumba el proceso ni el pool.
10. **Router con handlers directos:** el manifest se recorre y despacha.

---

## 8. Spikes: resultados

| # | Spike | Veredicto | Evidencia |
|---|---|---|---|
| 1 | `proc ... {.passive, closure.}` | ✅ existe | `let s: Step = inc1; s(41)` → 42 |
| 2 | `delay`/`submit`/`suspend` | ✅ | costura completa → 42 |
| 3 | CPS en genéricos | ❌ | concept + impl passive → “C does not match constraint” |
| 4 | `of Box[T]` | ⚠️ | funciona en `if`, no en `case`; conversión chequeada |
| 5 | concept `typedesc[Self]` | ✅ | `Result[Self, Fault]` incluido |
| 6 | `Exchange` `ref object` | ✅ | sin aliasing |

### Repro de H1 (histórico, ya resuelto)

`@nim
import std/syncio

proc chain(a: proc (x: int): int {.passive, closure.}): proc (x: int): int {.passive, closure.} =
  result = proc (x: int): int {.passive, closure.} =
    result = a(x)

proc inc(x: int): int {.passive.} = x + 1

let f = chain(inc)
echo f(3)
`@

En 0.6.5 el mismo programa imprime `4` sin errores. Lo destrabó
`ac7bf21a` (sigmatch: keep the closure conversion when narrowing a routine
choice, #3320), que también arregla el path LLVM. El repro queda como
test de regresión histórico.

---

## 9. Roadmap

| Hito | Contenido | Criterio de salida |
|---|---|---|
| **F0** | monorepo `stratus/`: manifiestos `.nimk` (con `.nimble` renderizado para pnak), `nimony.paths`, `pnak.nif`, CI con los checks 2 y 3 | `nimony c` de un hello-world del monorepo |
| **M0** | `dep` completo + consumidor headless | test 6; `override`; dos scopes |
| **M1** | `http` mínimo: Exchange, Response, Fault, IntoResponse, `problemJson`, adapter a `std/httpserver`, costura | GET real; 404 por Fault; streaming; handler sin socket |
| **M2** | router + `mount` + `seal` + manifest | tests 4 y 6 |
| **M2.5** | composición `Middleware` en `http`: around, `onResponse`, por ruta | ✅ hecho; fábricas puras verificadas |
| **M3** | adaptadores de aridad (plugin/templates tipados), validador del grafo DI | azúcar multi-parámetro; H5 sigue bloqueando |

Estado: F0, M0, M1, M2 y M2.5 completos. Siguiente paso concreto: **M3** (azúcar de aridad) cuando H5 avance; el validador del grafo DI es independiente.

Backlog de mejoras: [enhancements/roadmap.md](enhancements/roadmap.md).

---

## 10. Lo que NO se hace

- Sin templates, sin SQL/DB.
- Sin `req.locals` stringly-typed → `Key[T]` infalsificable.
- Sin auto-wiring por reflexión → factories explícitos.
- Sin DSL de macros → plugins, y solo donde quitan boilerplate real.
- Sin re-implementar framing HTTP → `std/httpserver` ya paga esos bugs.
- Sin `async`/`await`/`Future` → `.passive` + `delay`/`suspend`.
- Sin body ilimitado: `Config.bodyLimit` es el límite efectivo; `Body.limit`
  todavía no se aplica.
- Sin paquete de vocabulario propio.
- Sin ramas por estilo de despliegue en el kernel.
- Sin promesa de cero coste.
- **Sin forcejear contra 0.6.5:** si el compilador no lo expresa, se rodea y se documenta; no se tapa con casts ni con capas no chequeadas.

---

## Apéndice A — Mapa de std usado

| Módulo | Uso |
|---|---|
| `std/httpserver`, `std/http/httpmsg`, `std/http/httpparse`, `std/http/httpwire`, `std/http/httpcoding`, `std/http/httpdate` | Transporte; tags; no se reescribe |
| `std/ioring` | `Deadline`, `never`, `afterMs`, `earlier` |
| `std/threadpool` | `initPool`, `submit`, lanes; `isPoolWorker` |
| `std/parklocks` | Mutex que parquea la tarea |
| `std/channels` | Comunicación entre tareas |
| `std/streamio` | `Reader`/`Writer`: el streaming |
| `std/result` | `Result[T,E]` |
| `std/uri`, `cookies`, `json`, `logging`, `tables`, `strutils`, `times`, `monotimes` | Utilidades |
| `httpclient`, `websocket`, `tls`, `mimetypes` | Cuando se necesiten |

## Apéndice B — Correcciones sobre v0.1

| Corrección | Motivo |
|---|---|
| `Reject` con status/cuerpo → `Fault` + `FaultRenderer` | El status es política, no semántica |
| Representación por negociación → por montaje | Composición > comportamiento implícito |
| El DI consume los paquetes, no al revés | Independencia de hojas |
| Bridges obligatorios → glue en app/bundle | 4 líneas no justifican un paquete |
| `faultPages` como librería → política de la app | El 404 no lo sabe ninguna librería |
| `Handler` devuelve void | `delay` no captura retornos (H3) |
| `of Box[T]` → `cast[Box[T]]` | `case of` no estrecha; el cast es más barato (H4) |
| `Service[I,O]` concept → composición monomórfica | H2 resuelto; el azúcar de aridad sigue en M3 por H5 |

## Apéndice C — Invariantes para el futuro

1. Flechas hacia std, siempre; nadie depende del bundle.
2. Toda política del framework es un valor reemplazable.
3. El grafo sirve headless.
4. `seal()` produce un manifest consumible.
5. El bundle es `requires` + wiring, casi sin código propio.
6. Cualquier rama del kernel sobre “estilo de app” es un bug de diseño.
7. Toda restricción impuesta por el compilador se documenta con su repro; no se esconde.

## Apéndice D — Hallazgos del compilador (0.6.5)

| ID | Hallazgo | Impacto | Estado |
|---|---|---|---|
| H1 | Un `{.passive, closure.}` que llama a un parámetro closure rompía los 3 backends | Bloqueaba `kit` y middleware around | **Resuelto** en 0.6.5 (`#3320`); repro imprime `4` |
| H2 | Un impl `.passive` no satisfacía un `concept` | Bloqueaba `Service[I,O]` | **Resuelto/verificado**; `kit` queda por H5 |
| H3 | `delay` rechaza llamada indirecta, retorno de valor y `.raises.` | Fija la forma de `Handler` y `serveConn` | Sigue vigente |
| H4 | `case of` no estrecha refs; `ok(v)` no siempre infiere `E` | DI con `cast`; `ok[T,E]` explícito | Sigue vigente |
| H5 | Un template no puede llamar un param `untyped` o `typed` dentro de un proc literal | Azúcar multi-parámetro a M3 | Sigue vigente; probado en 0.6.5 |
| H6 | Un alias de proc `{.closure.}` se bajaba como nimcall en temporales passive | Bloqueaba renderers con config | **Resuelto**; `FaultRenderer` es `ref object` con `render` |
| H7 | `T(@[])` para un alias de `seq` dispara un bug de `isTrivial` | Constructores de headers | Sigue vigente; `newSeq[Header]()` |

## Apéndice E — Desviaciones respecto de v0.2 (historial)

Movido del README para dejar la portada corta. Registra cómo la implementación
se separó del diseño v0.2; el estado vigente de router, grupos, middleware y
limitaciones está en [http-reference.md](http-reference.md),
[composition.md](composition.md) y [enhancements/roadmap.md](enhancements/roadmap.md).

- **Router:** trie por segmentos para `dispatch` (hijos estáticos ordenados con
  búsqueda binaria + un `:param` por nodo). La interfaz (`Route`, `Sealed`,
  manifest) no cambió.
- **Grupos:** un grupo es un `Router` con `prefix`; `group(p)` construye y
  `mount` adjunta. Los prefijos se normalizan al construir/montar y se componen
  en `seal()`; middleware y renderer se heredan por subárbol. `seal()` rechaza
  ciclos, `:params` en prefijos y rutas de la misma forma con distinto nombre de
  param.
- **Middleware:** composición around en `seal()`, `onResponse` por subárbol y
  middleware por ruta. Las fábricas son puras (`{.closure, noSideEffect.}`).
- **`FaultRenderer`:** es un valor `ref object` con `render`, no un alias de
  proc. Captura configuración sin H6 y sin carreras de representación.
- **`LaneLocal`:** eliminado del DI. Un lane será un scope de larga vida en
  `stratus` cuando M3 lo necesite; el kernel no conoce threads.
- **Deadlines:** se guardan en el `Exchange` y el listener aplica `requestMs`;
  no hay aún `earlier` por ruta.
- **Upgrade:** responde 101; todavía no entrega los streams de `takeStreams()`
  al handler.
- **Body:** se lee eager con límite; pasado el límite → 413 y cierre.
