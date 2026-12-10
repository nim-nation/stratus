# Observabilidad

**Estado:** guard defensivo de 500 hecho (`answer` envuelve el dispatch); el logging por request desde los workers del pool sigue pendiente porque los handlers son thread-local. Ver [roadmap](roadmap.md) (P0/P2).

## Logging por request

### Estado

`std/logging` guarda los handlers en un `threadvar`:

```nim
handlers {.threadvar.}: seq[Logger]
```

El ejemplo registra el logger en el hilo principal:

```nim
var logger = newConsoleLogger(fmtStr = verboseFmtStr)
addHandler(logger)
info("running on port ", port)
```

Eso funciona para el arranque. **No funciona desde un handler HTTP**, porque
los handlers corren en workers del pool y cada worker tiene su propia lista
de handlers vacía.

### Propuesta

Una de estas, en orden de preferencia:

1. **Hook de worker**: un `Config.onWorkerStart: proc ()` que `run` llame una
   vez por worker, donde la app registra su logger. Requiere que
   `std/threadpool` permita inicializar cada worker; si no, hay que agregar
   una tarea de inicialización por lane.
2. **Logger propio de stratus**: un logger thread-safe que no dependa de
   `std/logging`; el middleware de logging escribe ahí.
3. **Middleware de logging con `syncio`**: simple, pero las líneas de varios
   workers pueden intercalarse; aceptable para desarrollo, no para producción.

### Aceptación

- Un `info` dentro de un handler aparece en la salida.
- La solución documenta si el logger es por worker o compartido.
- El ejemplo no promete logging por request si no está configurado.

## Excepciones y 500

### Estado

El guard ya está en `answer(sealed, x)` (`router.nim`): envuelve el dispatch,
atrapa `ErrorCode` y una excepción `ref` catchable, y responde 500. `serveConn`
solo conserva los errores de conexión:

```nim
answer(sealed, x)
emit(x, conn, res)
```

El 500 no expone el `$e`: `problemJson`, `faultText` e Inertia ocultan el
detalle de `Internal`. El catch es defensivo: el `Handler` público es
no-raising, así que no se puede ejercer con un handler normal; el test
cubre el camino de `x.fail(internal(...))` y el renderer seguro.

### Propuesta

Los tests del renderer seguro ya están (`test_fault` y
`test_inertia_errors`). Falta, si el toolchain permite un handler `raises`,
el test del catch. Cuando exista un logger por worker, loguear el código del
error. Cuidado con no emitir dos respuestas si ya se había empezado a
escribir; el `try` cubre el dispatch, no el `emit` ya iniciado.

### Aceptación

- Un handler que lanza responde 500 (cuando el toolchain lo permita).
- El proceso y el pool siguen vivos.
- El renderer seguro de 500 tiene test y corre en CI.

## Request ID y tracing

Implementado: `requestIdMiddleware` (`stratus/http/requestid`) genera un UUID
v7 (`glyph`), reutiliza un `X-Request-ID` entrante válido, lo bindea en el
scope y lo devuelve en la respuesta. El handler lo lee con `requestId(x)`;
no hizo falta un campo nuevo en `Exchange`.

```nim
let app = stratus(g).around(requestIdMiddleware())
```

Un 413 anterior al dispatch no lleva id todavía. Lo que falta es el
`trace`/`span` mínimo y el logging estructurado para correlacionar logs.

## Métricas

No hay contadores de requests, errores, latencia ni tamaño. Un middleware
`timing` puede medir, pero falta un destino (log, Prometheus, stdout JSON).
Mantenerlo como política de app, no en el kernel.

## Prioridad

Ver [roadmap.md](roadmap.md). Logging por worker y excepción → 500 son P2/P0
respectivamente; request-id y métricas pueden esperar.