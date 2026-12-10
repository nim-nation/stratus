# Router

**Estado:** núcleo P0 hecho en 0.6.5 (middleware de app en 404, rutas duplicadas, trie y prefijos sin alloc); pendientes P1 `RouteDef.render` y terminal de 404 reemplazable. Ver [roadmap](roadmap.md).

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

## Hecho: grupos (2026-12-05)

- Un grupo es un `Router` con `prefix` relativo. `group(p)` construye;
  `mount(g)` usa ese prefijo y `mount("/otro", g)` lo compone. Es la forma
  recomendada; `mount("/api", routes()...)` queda como forma de bajo nivel
  y `mount("/", ...)` no es un idioma.
- Prefijos normalizados en construcción/mount: `"api"`, `"api/"` y
  `"//api//"` son `/api`; `"/"` es la raíz.
- `flatten` compone el prefijo efectivo y hereda **middleware y renderer**
  como una sola cadena por subárbol. `rendererSet` viaja con la herencia.
- El 404 bajo un prefijo usa la cadena y el renderer del subárbol que lo
  posee; el prefijo más largo gana. El fallback raíz sigue siendo de la app.
- `seal()` detecta ciclos de mounts (`reCycle`) y `:params` en prefijos
  (`reParamInPrefix`), y valida duplicados por **forma**, no por string:
  `/u/:id` y `/u/:userId` colisionan.
- `dispatch` y el trie no cambiaron: los grupos son trabajo de `seal()`.

### Medición

Pre/post stratus-only (`text users mw big`, 5 runs, mediana) en
`benchmarks/history/`:

| endpoint | req/s pre | req/s post | Δ req/s | p99 pre | p99 post | Δ p99 |
|---|---:|---:|---:|---:|---:|---:|
| text | 128,756 | 127,941 | −0.6% | 0.819 | 0.821 | +0.2% |
| users | 127,621 | 124,956 | −2.1% | 0.827 | 0.840 | +1.6% |
| mw | 122,648 | 126,692 | +3.3% | 0.909 | 0.838 | −7.8% |
| big | 11,529 | 11,982 | +3.9% | 7.256 | 7.086 | −2.3% |

Dentro del ruido (±5% entre corridas; el umbral de aceptación es ±3% para
req/s y p99). No hay regresión: los dos `CHANGE` son mejoras.

Escala del router (`benchmarks/stratus/router_scale.sh`, 3 runs):

| rutas | grupos | seal | first req/s | last req/s | 404 req/s |
|---:|---:|---:|---:|---:|---:|
| 120 | 0 | 0.15–0.26 ms | ~123–130k | ~126–129k | ~123–128k |
| 120 | 12 | 0.09–0.19 ms | ~122–129k | ~126–129k | ~126–129k |
| 1000 | 0 | 5.8–7.8 ms | ~127–129k | ~126–129k | ~126–128k |
| 1000 | 12 | 3.5–8.2 ms | ~127–129k | ~127–129k | ~127–128k |
| 10000 | 0 | ~520–581 ms | — | — | — |
| 10000 | 12 | ~324–338 ms | — | — | — |

Lectura:

- 120 y 1000 rutas no muestran degradación de throughput; el trie mantiene
  first/last/404 en el mismo rango.
- Los grupos no agregan niveles de dispatch: el trie es plano por segmento.
- El costo real es la cantidad de rutas. A 10k, `seal()` tarda cientos de ms,
  sobre todo por la inserción ordenada de hijos del trie y la validación
  O(n²). Con 12 grupos el root tiene 12 hijos en vez de 10k, por eso sella más
  rápido. Si una app llega a 10k rutas, la palanca es la validación/inserción,
  no lazy loading. Para apps normales (<1k) el arranque es milisegundos.

## Pendiente

0. **Terminal de 404 reemplazable (SPA / 404 propio).** Hoy el 404 de un
   prefijo es fijo: `fallbacks[fi][3]` renderiza el fault. Una SPA necesita
   que "no matcheó nada" pueda responder 200 con su índice, y una app
   necesita un 404 propio sin montar un middleware.
   - API prevista: `Router.fallback(h)` reemplaza el handler de 404 del
     prefijo (el renderer queda para `fail`). El handler corre después de
     la cadena `around`/`onResponse` del subárbol y antes de nada más; puede
     responder 200, 404 o llamar `x.fail`.
   - Alternativa "más Express": `get("*", h)` (catch-all) en el trie. Toca
     `matchTrie` (precedencia después de estático y `:param`) y compite con
     el 404 del prefijo; el terminal es más chico y sirve también para un
     404 HTML propio.
   - Mientras tanto: `spaFallback(a; skip = "/assets/")` reescribe un 404
     **no matcheado** (`x.matched`) que acepta HTML. Funciona, pero se lee
     como fontanería; migrar cuando exista `Router.fallback`.
   - Prioridad actual: **P1** (fila del roadmap).
1. **`RouteDef.render`.** Hoy el renderer se elige por subárbol
   (`Router.render`) o por request (`inertiaMiddleware`). `RouteDef` no lo
   tiene.
   - Cuándo implementarlo: cuando haga falta una excepción **por ruta** dentro
     de un grupo que ya eligió otro formato. Ejemplos: un webhook dentro de una
     app Inertia que debe responder errores JSON, o un healthcheck con errores
     de texto dentro de un grupo `problemJson`.
   - Con Inertia como único renderer y grupos para separar API, no hace falta:
     `inertiaMiddleware` ya cubre el default y un grupo cubre el subárbol.
   - API prevista: `RouteDef.render(f)` setea `renderer`/`rendererSet`; en
     `flatten`, si `rt.rendererSet` gana el de la ruta, si no el del
     subárbol. El fallback 404 del subárbol no cambia.
   - Prioridad actual: **3/10**. Sube a 6/10 cuando convivan API JSON e Inertia
     en el mismo grupo y aparezcan excepciones puntuales.
2. **Nombre de middleware en el manifest**: hoy el manifest lista rutas, no
   la cadena; útil para docs y tracing.
3. **Seal a 10k rutas**: solo si aparece ese caso. La validación de forma es
   O(n²) y la inserción de hijos del trie mantiene el `seq` ordenado. Las
   palancas serían una `Table` por `(método, forma)` y construir los hijos
   sin ordenar + `sort` una vez. Con <1k rutas sella en milisegundos; no lo
   haría antes de tener una app que lo pida.

## Ganancia

- Trie: hecho; el peor caso a 120 rutas subió ~6.7% y quedó en ruido.
- `normalizePrefix`: los prefijos se normalizan al construir/montar; el 404
  solo compara. `trimSlash` ya no existe.
- Manifest con middleware: tooling, no throughput.

## Estado

Middleware around, `onResponse` y middleware por ruta implementados y
testeados. El 404 no matcheado pasa por la cadena del subárbol, `seal()`
valida duplicados, los prefijos de fallback se normalizan una sola vez y el
dispatch usa trie. El middleware de app en 404 y las rutas duplicadas ya
están resueltos; `x.matched` distingue una ruta matcheada de un path sin
ruta (lo usa `spaFallback`). Quedan `Router.fallback`, `RouteDef.render` y
el nombre de middleware en el manifest.
