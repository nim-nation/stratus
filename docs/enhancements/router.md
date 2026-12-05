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

## Hecho en 0.6.5

- **`onResponse` puro** por subárbol y por ruta: `proc (r: var Response)`.
  Se compone con CPS (H1 resuelto) y corre después del terminal, incluso del
  404 de una ruta matcheada.
- **Middleware por ruta**: `routes().get("/x").around(mw).handle(h)`; sin
  montar un sub-router en `/`.
- **`FaultRenderer` configurable**: es un valor `ref object` con `render`;
  captura configuración sin H6.
- Composición en `seal()`: la cadena se arma una vez y `dispatch` llama un
  solo `entry`.

## Pendiente

1. **Middleware de app en 404 no matcheados.** Hoy `dispatch` va directo a
   `x.fail` y no ejecuta la cadena de app. Propuesta: componer una entrada
   de router con el fallback y guardar cadenas por prefijo para que también
   corra el middleware del `mount`.
2. **Rutas duplicadas.** Validar `(método, path)` en `seal()` y fallar con
   un error de router; no enterrarlo en `DepError.Failed`.
3. **`RouteDef.render`.** Agregar renderer por ruta; hoy solo `Router` y
   `App` lo tienen.
4. **Trie** para 100+ rutas; hoy el scan lineal está bien para <50.
5. **`trimSlash` sin alloc** en 404: precomputar prefijos normalizados en
   `seal()`.
6. **Nombre de middleware en el manifest**: hoy el manifest lista rutas, no
   la cadena; útil para docs y tracing.

## Ganancia

- Trie: solo con muchas rutas.
- `trimSlash`: solo errores.
- Manifest con middleware: tooling, no throughput.

## Estado

Middleware around, `onResponse` y middleware por ruta implementados y
testeados. El 404 no matcheado ya pasa por la cadena del subárbol y
`seal()` valida duplicados; el trie y `trimSlash` quedan para la próxima.
