# Observabilidad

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

`Exchange` no tiene un request id. Un middleware `around` puede generarlo y
guardarlo en un header, pero hace falta un lugar canónico para leerlo:

```nim
func requestId(): Middleware
```

Opciones:

- header de respuesta (`x-request-id`);
- campo `requestId*: string` en `Exchange`;
- ambos, con el campo como fuente de verdad.

También falta un `trace`/`span` mínimo para correlacionar logs. No es
necesario para M2; sí para producción.

## Métricas

No hay contadores de requests, errores, latencia ni tamaño. Un middleware
`timing` puede medir, pero falta un destino (log, Prometheus, stdout JSON).
Mantenerlo como política de app, no en el kernel.

## Prioridad

Ver [roadmap.md](roadmap.md). Logging por worker y excepción → 500 son P2/P0
respectivamente; request-id y métricas pueden esperar.