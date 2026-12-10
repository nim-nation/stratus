# Middleware

## Estado

Implementado sobre Nimony 0.6.5. El bloqueo que quedaba era H1: componer
closures `{.passive.}` rompía los backends. `ac7bf21a` (*sigmatch: keep the
closure conversion when narrowing a routine choice*, #3320) lo resuelve y
también arregla el path LLVM. H2 (concept + impl passive) y H6 (alias de
closure en temporales passive) también quedaron resueltos.

El núcleo de middleware around, `onResponse` y middleware por ruta está implementado; los helpers de app (`cors`, `timing`, `responseHeader`; `requestIdMiddleware` ya existe) siguen pendientes según el [roadmap](roadmap.md).

## Modelo

```nim
type
  Handler* = proc (x: Exchange) {.passive, closure.}
  Middleware* = proc (next: Handler): Handler {.closure, noSideEffect.}
  ResponseFilter* = proc (r: var Response) {.closure.}
```

- `Middleware` es una **fábrica**: recibe el siguiente `Handler` y devuelve
  otro. Es `func`/`noSideEffect` y corre en `seal()`, no por request.
- El `Handler` que devuelve es `{.passive, closure.}`: puede llamar `next` y
  suspender.
- `ResponseFilter` recibe `var Response` porque `bkStream` es move-only; no
  se puede devolver una copia.

## Pureza: garantía, no convención

El tipo `Middleware` lleva `{.closure, noSideEffect.}`. Eso hace que:

1. Un `proc` con side effects no se convierta a `Middleware`.
2. Una fábrica escrita como `func` tenga su cuerpo chequeado: `echo`, I/O o
   una llamada a un proc `.passive.` no compilan.
3. `chain`, `filter`, `onResponse` y `terminal` puedan ser `func`.

`ci/check_middleware_purity.sh` compila un caso puro y tres impuros
(`proc` impuro, `func` con `echo`, `func` con llamada passive); falla si
alguno de los últimos compila.

La regla de diseño es: **la fábrica no suspende; el handler que devuelve sí**.
Si la fábrica se marca `.passive`, el codegen falla o emite warnings de
representación. No se marca.

Límite honesto: el tipo `Middleware` describe el **valor** que se guarda, no
la función que lo construyó. Un `proc` que haga side effects antes de
devolver un `Middleware` puro compila; por eso la regla pública es escribir
la fábrica como `func`, y el CI verifica que un `func` impuro o con llamada
passive falle. En 0.6.5 no hay una forma de exigir "esta función es pura"
en la firma de montaje sin perder la ergonomía de parámetros de configuración.
La composición en sí (`chain`) nunca llama al mundo.

## Composición

```nim
func chain*(last: Handler; mws: seq[Middleware]): Handler =
  result = last
  var i = mws.len - 1
  while i >= 0:
    result = mws[i](result)
    dec i
```

- Orden: `mws[0]` es el más externo; corre primero y termina último.
- App → mount → ruta → handler; los post-filtros al revés.
- `filter(h)` adapta un pre-handler: corre `h` y solo llama `next` si no
  respondió.
- `onResponse(f)` llama `next` y, si el exchange quedó respondido, muta
  `x.pending` con `f`.
- `terminal(h)` pone el 404 de una ruta matcheada **dentro** de la cadena,
  para que los post-filtros también lo vean.
- La cadena se arma una sola vez en `seal()`; `dispatch` llama un solo
  `entry`. No hay loop de middleware por request.

## API de montaje

```nim
let api = group("/api")
  .before(auth)                    # pre-handler del subárbol
  .onResponse(addRequestId())     # post-proceso del subárbol
  .get("/users", listUsers)
  .get("/admin")
    .before(auth)                  # middleware de una sola ruta
    .onResponse(addCacheHeaders())
    .handle(admin)

let app = stratus(g)
  .around(withServerTag())              # around de toda la app
  .mount(api)
```

También `routes().get("/x").around(mw).handle(h)` y
`routes().route("GET", "/x").around(mw).handle(h)`. El grupo es la forma
recomendada para un prefijo compartido; `mount("/api", routes()...)` queda
para un subárbol de un solo uso.

Las keywords no se mezclan: `before(Handler)`, `around(Middleware)`,
`onResponse(ResponseFilter)` y `render(FaultRenderer)`.

Se eliminó el workaround de `mount("/", ...)` por ruta: `RouteDef` existe
solo para construir esa ruta con su propia cadena.

## FaultRenderer

`FaultRenderer` es un valor:

```nim
type
  FaultRenderer* = ref object
    fn: proc (x: Exchange; f: Fault): Response {.closure.}

func renderer*(fn: proc (x: Exchange; f: Fault): Response {.closure.}): FaultRenderer
proc render*(r: FaultRenderer; x: Exchange; f: Fault): Response
```

`problemJson()` y `faultText()` devuelven `FaultRenderer`. Un renderer con
configuración captura lo que necesite en `fn`; no depende de un alias closure
ni de H6. Recibe el `Exchange`, así que puede mirar `Accept`, locale o los
headers de la request; los renderers puros lo ignoran. `x.fail(f)` hace
`x.respond(x.renderer.render(x, f))` y cae a un 500 de texto si el renderer
falla. `rendererSet` marca un renderer montado explícitamente: un puente de
fallback (por ejemplo el de Inertia) solo reemplaza el default.

## Tests

- `tests/test_middleware_chain.nim`: orden, short-circuit, post headers/body,
  404 visible por `onResponse`.
- `tests/test_router_middleware.nim`: app/mount, orden y short-circuit.
- `tests/test_router_route_middleware.nim`: `RouteDef`, ruta genérica,
  post-filtros por ruta.
- `tests/test_renderer_closure.nim`: renderer con prefijo capturado.
- `ci/check_middleware_purity.sh`: pureza de fábricas.
- `tests/integration.sh`: servidor real con un around que agrega
  `x-stratus: demo`.

Los tests de router bajo LLVM fallan por un bug preexistente del backend
(no por este cambio): el CI usa C, que es el backend verde. El repro de H1 y
la composición directa sí pasan en LLVM.

## Pendientes conocidos

El índice priorizado está en [roadmap.md](roadmap.md). La comparación con
otros stacks está en [middleware-factories.md](middleware-factories.md).

### Correctitud

- ~~**Middleware de app en 404 no matcheados.**~~ Hecho: el 404 corre la
  cadena del subárbol. Ver [roadmap.md](roadmap.md).
- ~~**Rutas duplicadas silenciosas.**~~ Hecho: `seal()` devuelve `SealError`.
- **Excepción sin 500.** `answer()` responde 500 como guard defensivo; el
  `Handler` público es no-raising, así que no hay test ejercitable desde un
  handler normal. Ver [observability.md](observability.md).

### API

- **`RouteDef.render`**: `Router` y `App` lo tienen; una ruta suelta no.
- **Helpers**: `responseHeader`, `cors`, `timing`; `requestIdMiddleware` ya
  está implementado en `stratus/http/requestid`.
- Nombre de middleware en el manifest (tooling/tracing).

### Performance

- Headers por TagId y alloc de `seq[Header]` por respuesta; ver
  [headers.md](headers.md) y [parser-serializer.md](parser-serializer.md).

### Compilador

- Azúcar de aridad (M3): sigue bloqueado por H5.
- H7 sigue roto; H3 sigue exigiendo la costura `runStep`.