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

## Hecho: trie de dispatch (2026-12-05)

- `Sealed` guarda un trie por segmentos: hijos estáticos ordenados (búsqueda
  binaria) y un hijo `:param` por nodo. `dispatch` ya no escanea la lista de
  rutas; el `:param` se extrae después del match, sobre la ruta elegida.
- Precedencia: estático antes que `:param` en cada nodo; entre rutas del
  mismo nodo, orden de inserción. Un terminal con método distinto hace
  backtrack a otra rama.
- Medido con 120 rutas (`benchmarks/stratus/router_scale.nim`, 10 runs):
  última ruta 129.644 req/s vs 121.525 antes (+6.7%); ahora iguala a la
  primera ruta. Baseline de 6 rutas sin regresión (dentro de ±3%).

## Pendiente

1. **`RouteDef.render`.** Agregar renderer por ruta; hoy solo `Router` y
   `App` lo tienen.
2. **Nombre de middleware en el manifest**: hoy el manifest lista rutas, no
   la cadena; útil para docs y tracing.

## Ganancia

- Trie: hecho; el peor caso a 120 rutas subió ~6.7% y quedó en ruido.
- `trimSlash`: ya no asigna en 404 (prefijos normalizados en `seal()`).
- Manifest con middleware: tooling, no throughput.

## Estado

Middleware around, `onResponse` y middleware por ruta implementados y
testeados. El 404 no matcheado pasa por la cadena del subárbol, `seal()`
valida duplicados, los prefijos de fallback se normalizan una sola vez y el
dispatch usa trie. El middleware de app en 404 y las rutas duplicadas ya
están resueltos; quedan `RouteDef.render` y el nombre de middleware en el
manifest.
