# Router

## Hecho en esta iteración

- `Route` es un `ref object`: `findRoute`/`dispatch` copian un puntero, no
  los `seq` de segmentos y middleware.
- Match sin `splitPath` por request: comparación en sitio; solo un `:param`
  asigna su valor.
- Headers preasignados en `requestOf` (una asignación).
- Nombre del método lazy (`methodName()` solo en 404/logs).

Medido (5 runs, stratus solo): text +0.6% / p99 −6.2%; users +1.7% / p99
−11.2%; mw +0.3% / p99 −2.2%; big en ruido (−3.2%, p99 +0.4%).

## Pendiente

1. **Trie** para 100+ rutas; hoy el scan lineal está bien para <50.
2. **`onResponse` puro** por ruta/subárbol: `proc (Response): Response`, sin
   CPS. Habilita logging, headers y compresión sin el `Chain` bloqueado por H1.
3. **Middleware por ruta**: hoy se logra montando un sub-router en `/`; una
   API `route.use(...)` sería más directa.
4. **`trimSlash` sin alloc** en 404: precomputar prefijos normalizados en
   `seal()`.
5. **`FaultRenderer` configurable**: hoy es nimcall (H6); un `ref object` con
   `render` permitiría capturar configuración.

## Ganancia

- Trie: solo con muchas rutas.
- `onResponse`: feature, no throughput.
- `trimSlash`: solo errores.

## Estado

Los puntos 1–4 del “Hecho” están implementados y medidos. El resto queda
para la próxima.
