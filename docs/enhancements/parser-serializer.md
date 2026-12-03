# Parser y serializer: cómo pelearle a Go

## Estado medido

| Stack | text req/s | p99 | CPU | RSS |
|---|---:|---:|---:|---:|
| stratus (pool=4) | 86,858 | 1.282 ms | 311.5% | 14.3 MB |
| go | 101,586 | 2.533 ms | 331.3% | 24.6 MB |
| axum | 92,731 | 1.286 ms | 215.7% | 6.8 MB |

Axum logra más throughput con **menos** CPU y RAM: el objetivo de eficiencia
no es solo el parser, también el costo por request.

## Perfil (sample, `/text`, pool=4)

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

El parser y las allocs del framework son ruido. El costo está en `sendto`, y
stratus hace **dos writes por respuesta** (`sendHead` + `sendBody`). Bun/Go
coalescen head+body en uno. Ese es el gap per-core que queda.

El gap es ~13% en throughput. Las optimizaciones de router/headers dieron
+0.3–1.7% y p99 −2 a −11%: el resto está en el camino HTTP, no en el router.

## Dónde se va el tiempo (confirmado por perfil)

1. `emit`: `HttpMsg` + `prepare` + `addOtherHeader` + `sendHead`/`sendBody`.
2. `sendHead` y `sendBody` pueden ser **dos syscalls** por respuesta.
3. El request parsea a un árbol NIF; `requestOf` recorre y copia headers.
4. `Date` se formatea por respuesta.
5. `addOtherHeader` crea un nodo `xhdr` incluso para `Content-Type`, que tiene TagId.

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

Si no se precomputa, al menos escribir head y body en un buffer de salida y
hacer un solo write. Hoy el camino es `sendHead` + `sendBody`.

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

No implementado. El `HttpMsg` ya se reusa por conexión; el resto queda para
después de perfilar.
