# Scheduling y lanes

## Evidencia

| Config | text | users | mw | big | CPU |
|---|---:|---:|---:|---:|---:|
| `submit(..., -1)` (actual) | 86,654 | 86,255 | 87,018 | 11,206 | ~390% |
| round-robin sobre `workerCount` | 85,110 | 82,397 | 78,948 | 9,123 | 513–669% |

Repartir conexiones por lane **usa más cores y rinde menos**: users −4.5%,
mw −9.3%, big −18.6%, y p99 peor en users/mw. El work stealing del pool ya
balancea mejor; el round-robin rompe localidad y afinidad de IO.

## Propuestas

1. **Mantener `-1`**. No repartir a mano.
2. Medir `poolSize` (hoy `workerCount = cores - 1` = 13) contra 4/8 y contra
   `c=200`. Puede que 13 workers no sean el óptimo para 50 conexiones.
3. **Aceptar en paralelo**: el accept loop es single-thread. `SO_REUSEPORT` con
   N listeners (uno por lane) permitiría aceptar en varios threads. Es un
   cambio de runtime, no de kernel HTTP.
4. **Batch accept**: drenar conexiones listas por iteración si el ring lo
   permite, para amortizar el costo del accept.
5. Perfilar `reactorPoll`/`poolPollIo` y el costo de `submit` por conexión.

## Ganancia esperada

Incierta. El accept loop puede ser el límite a >100k; a 87k y 390% CPU hay
margen, pero el cuello no es obvio. Medir antes de cambiar. No repetir el
round-robin.

## Restricciones

- `delay()` es thread-affine; una conexión pertenece a su lane de vida.
- No romper la afinidad del io ring.
- H1 sigue bloqueando composiciones genéricas; el scheduling no lo toca.

## Estado

No implementado (el round-robin se probó y se revirtió). Queda como
experimento documentado.
