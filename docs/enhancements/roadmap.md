# Roadmap de mejoras

## Estado

La base está verde en Nimony 0.6.5: middleware around, `onResponse`,
middleware por ruta, `FaultRenderer` como valor, tests de pureza y benchmarks
re-medidos. Lo que sigue son mejoras, no deuda bloqueante.

Este documento es el índice. El detalle vive en los otros archivos de
`docs/enhancements/`. La comparación con Express, Bun, Elysia, Axum y Go está
en [middleware-factories.md](middleware-factories.md).

### Documentos de esta carpeta

- [router.md](router.md) — grupos, montaje, middleware de 404, rutas duplicadas y trie. **Hecho P0**; pendientes P1 `RouteDef.render` y terminal de 404 reemplazable.
- [middleware.md](middleware.md) — modelo de fábrica pura y cadenas around/onResponse. **Núcleo implementado en 0.6.5** (H1/H2/H6 resueltos); helpers de app pendientes.
- [observability.md](observability.md) — logging por request y guard de 500. **Parcial**: el guard defensivo está hecho; el logging desde workers, pendiente.
- [one-core.md](one-core.md) — mediciones y propuesta para 1 vCPU. **Análisis**; el default no arranca en 1 vCPU (AssertionDefect medido) y el accept-loop en el pool con `poolSize=1` es la mejora pendiente (P0/P1; ver nota en el documento y `benchmarks/README.md`).
- [scheduling.md](scheduling.md) — evidencia de pool size y lanes; complementa a [one-core.md](one-core.md).
- [vite-assets.md](vite-assets.md) — manifiesto/plugin de Vite para assets hasheados. **Diferido P2**.
- [headers.md](headers.md) — headers por TagId y alloc. **Propuesta P3**.
- [parser-serializer.md](parser-serializer.md) — perfil y optimizaciones de parser/serializer. **Medición + propuesta P3**.
- [middleware-factories.md](middleware-factories.md) — comparación conceptual con Express, Bun, Elysia, Axum y Go; los bocetos de Bun/Elysia no se compilaron.

Rendimiento en 1 core: el default actual no arranca en 1–2 cores (el pool de
import tiene 1 lane menos que el default) y `poolSize=1` usa dos hilos. Con
el accept loop en el pool y el principal dormido: 1.00 core, 71–75k req/s,
p99 0.80 ms, 8.4 MB RSS. Detalle en [one-core.md](one-core.md).

## Prioridades

| Prioridad | Tema | Detalle | Estado |
|---|---|---|---|
| **P0** | Middleware de app no ve los 404 no matcheados | [middleware.md](middleware.md), [router.md](router.md) | Hecho |
| **P0** | Rutas duplicadas silenciosas | [router.md](router.md) | Hecho |
| **P0** | Una excepción cierra sin 500 | [observability.md](observability.md) | Guard defensivo hecho; Handler no puede raise |
| **P0** | Grupos de rutas (prefijo + herencia) | [router.md](router.md) | Hecho |
| **P0** | 1 core: el default no arranca (crece el pool de lanes) | [one-core.md](one-core.md) | Encontrado; fix pendiente |
| **P1** | 1 core: accept loop en el pool / main dormido (+30% por core) | [one-core.md](one-core.md) | Medido; implementación pendiente |
| **P1** | `RouteDef.render` | [router.md](router.md) | Pendiente; 3/10 con Inertia como único renderer |
| **P1** | Límite por extractor (`Body.limit`) | [http-reference.md](../http-reference.md) | Pendiente; necesita API `Result` |
| **P1** | Helpers de middleware (`requestId`, `responseHeader`, CORS, timing) | [middleware.md](middleware.md) | `requestId` implementado; el resto pendiente |
| **P1** | Terminal de 404 reemplazable (SPA / 404 propio) | [router.md](router.md) | Pendiente; hoy `spaFallback` usa un middleware |
| **P2** | Manifiesto/plugin de Vite para assets hasheados | [vite-assets.md](vite-assets.md) | Diferido; `ui` + ETag alcanza por ahora |
| **P2** | Logging por request desde workers | [observability.md](observability.md) | Pendiente |
| **P3** | Re-perfilar y atacar headers/alloc | [parser-serializer.md](parser-serializer.md), [headers.md](headers.md) | Pendiente |
| **P3** | ioring: fstat por op, re-arm por op, delivery inline | [one-core.md](one-core.md) | Análisis; upstream/fork pendiente |
| **P3** | Trie y prefijos sin alloc en 404 | [router.md](router.md) | Hecho |
| **P4** | H7/H5/H3/H4 | [backend-design.md](../backend-design.md) | Bloqueado por compilador |

## P0 — Correctitud

### 1. Middleware de app en 404 no matcheados

**Hecho (2026-12-04).** `Sealed` guarda una cadena por prefijo (root incluido);
`dispatch` corre esa cadena en vez de fallar directo. `test_router_fallback`
cubre app + subárbol, renderer y un `before` que responde.

**Evidencia.** La cadena se compone por ruta. Si el path no matchea, `dispatch`
hace `x.fail(notFound(...))` y vuelve; nunca llama al `entry`. Probe:

```text
matched 200 header=yes
miss    404 header=
```

**Impacto.** Logging, CORS, security headers, request-id y timing de app no
cubren los 404. En Express/Go uno espera que sí.

**Propuesta.** Componer una entrada de router que envuelva también el fallback:
`chain(routerTerminal, appMiddleware)`. `dispatch` setea el renderer y llama esa
entrada. Para que también corra el middleware del `mount` (`/api` en
`/api/nope`), guardar una cadena por prefijo en `Sealed`, no solo el renderer.

**Aceptación.**

- `/nope` pasa por el `around`/`onResponse` de la app.
- `/api/nope` pasa por app + middleware de `/api` y usa el renderer de `/api`.
- Test unitario que falla si el header de la app no aparece en un 404.

### 2. Rutas duplicadas

**Hecho (2026-12-04).** `seal()` devuelve `SealError` con `RouterError`
(`reDuplicateRoute`/`reDuplicateParam`); `test_router_seal_errors` lo cubre.

**Evidencia.** `seal()` no valida `(método, path)`; `routes().get("/x", a).get("/x", b)`
lista las dos y gana la primera.

**Propuesta.** Validar en `seal()` y devolver `Err`. Hace falta un error de
router propio; no forzarlo dentro de `DepError.Failed`.

**Aceptación.** Duplicado exacto = error de arranque, con método y path en el
mensaje. También validar nombres de `:param` repetidos en una ruta.

### 3. Excepción sin 500

**Parcial (2026-12-04).** `answer()` envuelve `dispatch` y responde 500. El
guard es defensivo: `Handler` es no-raising por tipo, así que un handler
normal no puede lanzar un error catchable. Cubre errores de runtime no
tipados/futuros; no hay test ejercitable desde el tipo público actual.

**Evidencia.** `serveConn` atrapa todo con `except: discard` y cierra. Un
handler que lanza no produce respuesta.

**Propuesta.** Envolver el dispatch; en el `except`, intentar
`x.fail(internal(trace))`, emitir y recién después cerrar. Loguear el trace.

**Aceptación.** Un handler que lanza responde 500 y no tumba el proceso ni el
pool.

## P1 — API

### 4. Límite por extractor (`Body.limit`)

`Body.limit` está reservado y **no se aplica**. Hoy el único límite real es
`Config.bodyLimit`, que `serve.nim` aplica antes del dispatch (413). Para un
límite por ruta hace falta una API que pueda fallar:

```nim
proc bodyLimited*(x: Exchange; limit: int): Result[string, Fault]
```

No lo implementes como efecto lateral dentro de `get(x, Body)`: rompe la
lectura value-first y el handler no puede distinguir "body vacío" de "límite
excedido". Aceptación: un límite menor que `Config.bodyLimit` responde 413
sin ejecutar el handler, y el test cubre ambos límites.

### 5. `RouteDef.render`

`Router.render` y `App.render` existen; `RouteDef` no. Agregar
`renderer` a `RouteDef` y un parámetro a `addRoute`.

```nim
routes()
  .get("/admin").render(problemJson()).handle(admin)
```

### 6. Helpers de middleware

La fábrica es correcta pero verbosa. Agregar helpers puros:

```nim
func responseHeader(name, value: string): ResponseFilter
func requestIdMiddleware(): Middleware   # implementado en stratus/http/requestid
func cors(allowOrigin = "*"): Middleware
func timing(): Middleware
```

`responseHeader` es casi trivial; `requestIdMiddleware` ya existe y usa un
`V7Generator` thread-local; `cors` y `timing` son políticas de app, no kernel.

## P2 — Observabilidad

Ver [observability.md](observability.md). El resumen: `std/logging` usa
handlers thread-local; los workers del pool no heredan el logger del hilo
principal. Hace falta un hook por worker o un logger propio de stratus.

## P3 — Performance

Después del coalescing de 0.6.5 (#3318), el perfil cambió. Antes de optimizar
hay que volver a muestrear. Candidatos:

- Headers por TagId en request y response.
- `seq[Header]` por respuesta; evaluar almacenamiento inline o reutilizable.
- Trie para 100+ rutas: hecho; el peor caso a 120 rutas subió ~6.7%.
- Prefijos sin alloc en 404: hecho; `normalizePrefix` al construir/montar,
  el fallback solo compara.
- Benchmark `/mw-around` con 3 factories + `onResponse`, porque el `/mw`
  actual usa `.before` (pre-handlers).

Ver [parser-serializer.md](parser-serializer.md) y [headers.md](headers.md).

## P4 — Compilador

- **H7** sigue roto: `Headers(@[])` da `bug in isTrival computation`.
- **H5** sigue bloqueando el azúcar de aridad.
- **H3** sigue exigiendo la costura `runStep` para `delay`.
- **H4** no se re-probó en 0.6.5.

Cuando se arreglen, se borra el rodeo correspondiente y se actualiza
[backend-design.md](../backend-design.md).

## Lo que no se hace

- No volver a `use()` con tres significados. `before`, `around`,
  `onResponse`, `render`.
- No crear `stratus/kit` hasta que H5 permita el azúcar que lo justifica.
- No abstraer callables con un `concept` que no pueda expresar pasividad.
- No esconder límites del compilador con casts o capas no chequeadas.