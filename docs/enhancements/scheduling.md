# Scheduling y lanes

**Evidencia de medición** que complementa [one-core.md](one-core.md): palanca de pool size y lanes. El estado de las mejoras de 1 core está en el [roadmap](roadmap.md).

## Evidencia: pool size (la palanca real)

| pool | c=50 rps | p99 | cores | c=200 rps | p99 |
|---:|---:|---:|---:|---:|---:|
| 1 | 71,728 | 1.234 | 1.99 | — | — |
| 2 | 73,801 | 1.108 | 2.03 | — | — |
| 3 | 86,083 | 1.254 | 2.96 | — | — |
| **4** | 85,105 | 1.272 | 2.93 | **91,306** | **4.288** |
| 5 | 85,735 | 1.289 | 2.98 | — | — |
| 6 | 91,477 | 0.999 | 4.27 | 86,701 | 4.068 |
| 8 | 80,436 | 1.216 | 2.67 | — | — |
| 13 | 87,110 | 1.820 | 4.29 | 71,268 | **16.894** |

`std/ioring` arranca el pool **al importarse** (cores−1 workers) y
`initPool` es idempotente: `Config.poolSize` no se aplicaba. Ahora `run` hace
`shutdownPool(); initPool(cfg.poolSize)` al arrancar si el tamaño difiere, y el
default es `max(2, min(4, cores div 2))` (4 en 14 cores).

13 → 4: mismo throughput, p99 **1.8 → 1.28 ms** (c=50) y **16.9 → 4.3 ms**
(c=200), RSS **28–32 → 14–15 MB**, CPU **~4 → ~3 cores**.

## Evidencia: lanes

| Config | text | users | mw | big | CPU |
|---|---:|---:|---:|---:|---:|
| `submit(..., -1)` | 86,654 | 86,255 | 87,018 | 11,206 | ~390% |
| round-robin sobre `workerCount` | 85,110 | 82,397 | 78,948 | 9,123 | 513–669% |

Repartir conexiones por lane **usa más cores y rinde menos**: users −4.5%,
mw −9.3%, big −18.6%, y p99 peor en users/mw. El work stealing del pool ya
balancea mejor; el round-robin rompe localidad y afinidad de IO.

## Propuestas

1. **Mantener `-1`**. No repartir a mano.
2. El pool ya es configurable; medir 4/6 en otras cargas y con `c=200`.
3. **Aceptar en paralelo**: el accept loop es single-thread. `SO_REUSEPORT` con
   N listeners (uno por lane) permitiría aceptar en varios threads. Es un
   cambio de runtime, no de kernel HTTP.
4. **Batch accept**: drenar conexiones listas por iteración si el ring lo
   permite.
5. Perfilar `reactorPoll`/`poolPollIo` y el costo de `submit` por conexión.
6. **Hook de inicialización por worker** para logging/estado thread-local; ver
   [observability.md](observability.md).

## Ganancia esperada

El pool ya dio el mayor gane medido (p99 y RAM). El accept loop puede ser el
límite a >100k; medir antes de cambiarlo. No repetir el round-robin.

## Restricciones

- `delay()` es thread-affine; una conexión pertenece a su lane de vida.
- No romper la afinidad del io ring.
- `shutdownPool` al startup para honrar `poolSize` es un workaround del
  import-time init de `std/ioring`; hacerlo antes de aceptar conexiones.
- H1/H2 quedaron resueltos en 0.6.5; el scheduling no cambia por eso.

## Estado

Pool size implementado (default 4, configurable). Round-robin probado y
revertido.
