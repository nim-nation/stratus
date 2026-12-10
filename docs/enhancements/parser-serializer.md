# Parser y serializer: cómo pelearle a Go

**Estado:** medición y propuesta de rendimiento P3; hay que re-perfilar tras el coalescing de 0.6.5 (ver [roadmap](roadmap.md)).

## Estado medido

| Stack | text req/s | p99 | CPU | RSS |
|---|---:|---:|---:|---:|
| stratus (pool=4, 0.6.5) | **129,812** | **0.830 ms** | 277.7% | 14.4 MB |
| go | 118,395 | 1.326 ms | 566.9% | 24.7 MB |
| axum | 125,023 | 0.832 ms | 367.7% | 7.6 MB |

0.6.5 cambió el resultado: stratus lidera `/text` y p99. Axum sigue siendo
más eficiente por core y RAM (7.6 MB y 367.7% contra 14.4 MB y 277.7%);
el objetivo de eficiencia no es solo el parser, también el costo por request.

## Perfil histórico (sample, `/text`, pool=4, pre-coalescing)

```
kevent              3705   (espera de IO, no CPU útil)
__semwait_signal    2214   (workers idle)
__sendto            1109   ← el CPU real
read                 248
parseHeaderLine       20
makeUnique            18
rawAlloc              16
rawDealloc            13
```

El parser y las allocs del framework son ruido. El costo estaba en `sendto`:
stratus hacía **dos writes por respuesta** (`sendHead` + `sendBody`). Bun/Go
coalescen head+body en uno. Ese era el gap per-core.

**Ya cerrado upstream en 0.6.5** (`cacd6217`, #3318): `sendResponse` serializa
head + body y hace un solo flush. El salto de ~86k a ~130k en `/text` es ese
cambio, no el router. Las optimizaciones de router/headers habían dado
+0.3–1.7% y p99 −2 a −11%.

## Dónde se va el tiempo (confirmado por perfil)

1. `emit`: `HttpMsg` + `prepare` + `addOtherHeader` + `sendHead`/`sendBody`.
2. ~~`sendHead` y `sendBody` pueden ser dos syscalls~~ → resuelto con `sendResponse`.
3. El request parsea a un árbol NIF; `requestOf` recorre y copia headers.
4. `Date` se formatea por respuesta.
5. `addOtherHeader` crea un nodo `xhdr` incluso para `Content-Type`, que tiene TagId (sigue pendiente).

## Propuestas

### 1. Fast path para respuestas estáticas (mayor impacto)

Para una `Response` inmutable (status + headers + body) precomputar el bloque
completo:

```
HTTP/1.1 200 OK

Content-Type: text/plain; charset=utf-8

Content-Length: 13



Hello, World!
```

y escribirlo con **un solo** `write`/`writev`. Aplica a `/text`, `/json` y
`/big` (el body ya es un string ref-counted). El `Date` se cachea por segundo
y se parchea en el bloque, o se omite en el fast path si el servidor no lo
exige.

### 2. Coalescing head + body

**Resuelto upstream en 0.6.5** (`cacd6217`, *httpserver: coalesce head and
body into one flush*, #3318). `sendResponse` serializa head + body y hace un
solo flush; stratus hereda el cambio sin tocar `serve.nim`.

### 3. Headers por TagId

Usar `addHeader` para nombres conocidos (Content-Type, etc.) en vez de
`addOtherHeader`; el TagId ya existe en `HttpTags`. Evita nodos `xhdr` y
comparaciones de strings.

### 4. Date cacheado

Formatear `Date` una vez por segundo y reusar el string. Es un costo fijo por
respuesta que Go también paga, pero se puede amortizar.

### 5. Parser de request plano (opt-in, riesgo alto)

El parser de `std/httpserver` construye un árbol NIF por request. Un fast path
que lea request-line + headers a un array plano sería más rápido, pero es
**reescribir framing**, que el plan evita. Hacerlo como opt-in, con el parser
de std como fallback y los tests de conformidad de std como red.

## Ganancia esperada

- text/json: **5–15%** throughput, p99 −10–20%.
- big: 0–5% (I/O bound).
- Riesgo: alto en correctitud HTTP (HEAD, 204/304, Content-Length, Date).

## Cómo medir

- `sample <pid>` durante una corrida de `oha`; buscar `sendHead`,
  `sendBody`, `prepareInto`, `addOtherHeader`, `formatDate`.
- Contar syscalls con `dtrace`/`fs_usage` (macOS) o `strace` (Linux).
- A/B con 5 runs, c=50 y c=200, misma máquina.

## Estado

El coalescing de head+body ya está en 0.6.5. Stratus fue re-medido con la
suite completa (3 runs, c=50) y una corrida stratus-only de 5 runs; ver
`benchmarks/README.md`. El `HttpMsg` se sigue reusando por conexión.

## Después de 0.6.5

El cuello cambió: ya no son dos writes. Antes de optimizar de nuevo:

1. Re-perfilar con `sample` sobre `/text` y `/users`; buscar
   `requestOf`, `addOtherHeader`, `newSeq`, `formatDate`.
2. Medir allocs por respuesta: `text()`/`json()` crean `seq[Header]`.
3. Probar headers de response por TagId (ver [headers.md](headers.md)).
4. Recién después evaluar fast path precomputado y caché de `Date`.

Prioridades en [roadmap.md](roadmap.md).
