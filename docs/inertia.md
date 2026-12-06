# Inertia en stratus

El servidor Inertia v3 para Nimony. Es la otra mitad de `drift`: él arma el
page object, negocia HTML/JSON y habla los headers del protocolo; `drift` lo
renderiza en Solid 2. El módulo no conoce la base de datos, el router ni el
cliente: solo `stratus/http`, `vessel` (el binding por request) y `jot`.

```
src/stratus/http/inertia/request.nim   # headers -> RequestInfo
src/stratus/http/inertia/props.nim     # Page, prop builders, modos
src/stratus/http/inertia/config.nim    # Inertia, kInertia, RootTemplate, shared
src/stratus/http/inertia/page.nim      # props, page object, terminal con binding
src/stratus/http/inertia/middleware.nim # bind del adapter + handshake
src/stratus/http/inertia.nim           # umbrella
```

## Quick start

```nim
import std/[syncio, logging]
import stratus
import jot

var logger = newConsoleLogger()
addHandler(logger)

let sharedProps = @[
  shared("auth", proc (x: Exchange; b: JsonBuilder) {.closure.} =
    b.put(%*{"user": "ada"}))]

proc home(x: Exchange) {.passive.} =
  x.respondPage(page("Home").put("message", "Hello"))

# El adapter vive en el closure del middleware; el handler no lo recibe.
let app = stratus(newGraph())
  .around(inertiaMiddleware(inertia(version = "1", title = "Nimony × drift",
                                   shared = sharedProps)))
  .mount("/", routes().get("/", home))

proc main() {.passive, raises.} =
  run(app, defaultConfig(8080))
```

Dos detalles de Nimony 0.6.5 que el ejemplo ya respeta:

- Los argumentos con nombre llevan `=`, no `:` (`inertia(version = "1")`).
  Con `:` el parser lo lee como construcción de objeto y no compila.
- El `App` se arma a nivel de módulo. Un `App` local dentro de un proc
  `{.passive, raises.}` con middleware que captura algo se baja mal a C
  (bug de 0.6.5); a nivel de módulo compila.

## El ciclo de una request

| Request | Respuesta |
|---|---|
| Navegación del browser | HTML con `<script data-page="app" type="application/json">{page}</script>` y `<div id="app">` |
| Visita Inertia (`X-Inertia: true`) | El mismo page object como JSON, con `X-Inertia: true` y `Vary: X-Inertia` |
| `GET` con `X-Inertia-Version` viejo | `409` + `X-Inertia-Location` (el cliente recarga la página entera) |
| `POST/PUT/PATCH/DELETE` exitoso | `303` con `Location` (o `inertiaLocation` para un destino externo) |
| Visitante sin versión | Igual que versión vieja: `409`, recarga, la próxima visita ya trae la versión |

El handler siempre termina igual:

```nim
x.respondPage(p)
```

## La config no viaja por el handler

`inertiaMiddleware(ia)` bindea el adapter en el scope de la request y después
hace el handshake. `respondPage(p)` lo lee de ahí:

```nim
# composición (una vez)
let app = stratus(newGraph())
  .around(inertiaMiddleware(inertia(version = "1", title = "…")))
  .mount("/", routes().get("/", home))

# handler
proc home(x: Exchange) {.passive.} =
  x.respondPage(page("Home").put("message", "…"))
```

Es el mismo contrato que `x.fail(f)`: el handler aporta el valor y el
middleware montado aporta el renderer. `vessel` guarda el binding en el
`Resolver` de la request (`bindLocal`/`local`), así que no hay global, no hay
clave en el composition root y no hay forma de que el middleware y la página
usen adapters distintos.

`respondPage(x, ia, p)` sigue existiendo como forma pura: expone el adapter y
es lo que usan los tests. `kInertia` se exporta para bindear a mano:

```nim
x.scope.bindLocal(kInertia, inertia(version = "test"))
x.respondPage(page("Home"))
```

Si un handler llama `respondPage(p)` sin el middleware, la respuesta es un
500 genérico: es un error de wiring, no una página vacía. El texto
"adapter not bound" queda como detalle interno para el log (cuando exista
logging estructurado), no en el body. Montá `inertiaMiddleware` primero (el
más externo), así los `before` que responden páginas también ven el binding.

## Configuración del adapter

```nim
let ia = inertia(
  version = "1",                 # X-Inertia-Version; "" apaga el 409
  title = "Nimony × drift",      # <title> fallback
  id = "app",                    # id del mount y del <script>
  entry = "/src/views/app.tsx",  # módulo que sirve Vite
  shared = sharedProps,          # props de todas las páginas
  errorComponent = "Error")      # componente de la página de error
```

- `version = ""`: no hay handshake de versión; útil para tests, no para
  assets con cache.
- `errorComponent = ""`: apaga el puente de errores y deja el renderer del
  subárbol (normalmente `problemJson`). Si la entry no resuelve `Error`, es
  una alternativa; si la resuelve, no lo apagues.
- `entry` lo escribe el shell; el servidor no sirve el módulo.
- `title` solo se usa si la página no llama `withTitle()`.
- `withRoot(root)` reemplaza el shell; `withShared(props)` reemplaza el set
  compartido; `withErrorPage(name)` cambia el componente de error.

### Shared props

```nim
let sharedProps = @[
  shared("auth", proc (x: Exchange; b: JsonBuilder) {.closure.} =
    b.put(%*{"user": currentUser(x)})),
  sharedValue("app", "Nimony × drift")
]
```

- `shared` recibe el `Exchange`: úsalo para auth, tenant o flags que cambian
  por request.
- `sharedValue` captura un valor constante en `seal()`.
- Las shared se evalúan primero; una prop de página con el mismo nombre la
  reemplaza.
- No pongas datos de una sola página en shared: viajan en todas.

## API de request

```nim
if isInertia(x):
  let info = requestInfo(x)
  # info.isInertia, info.version, info.component
  # info.only, info.exceptData, info.reset, info.exceptOnce
```

- `isInertia(x)` es el check barato de `X-Inertia: true`.
- `requestInfo(x)` decodifica todos los headers una vez; es lo que usa
  `page.nim`. No inventes otra política de partial reload.
- `currentUrl(x, override)` devuelve path + query, o el override de
  `withUrl()`.
- `addVary(r)` agrega `X-Inertia` sin duplicar tokens existentes.
- `inertiaLocation(url, status = 409)` produce el 409 +
  `X-Inertia-Location` para un full visit/external redirect.
- `splitList(s)` es el parser de listas separadas por coma; está exportado
  para tests y adapters.

`X-Inertia-Reset` se decodifica en `RequestInfo.reset` pero **todavía no se
aplica**: no prometas reset de scroll/infinite scroll.

## El page object

La forma es fija: todas las claves viajan siempre, aunque estén vacías. Eso
hace que el cliente, los tests y el servidor vean el mismo documento en la
primera pintura, en una visita y en un partial reload.

```json
{
  "component": "Users/Index",
  "props": { "users": [], "errors": {} },
  "url": "/users?page=2",
  "version": "1",
  "flash": {},
  "rescuedProps": [],
  "rememberedState": {},
  "deferredProps": { "default": ["stats"] },
  "mergeProps": ["feed"],
  "prependProps": [],
  "deepMergeProps": [],
  "matchPropsOn": ["feed.id"],
  "onceProps": { "countries": { "prop": "countries" } }
}
```

`props` incluye `errors` siempre: plano para la bolsa por defecto y anidado
para las bolsas con nombre (`props.errors.login.password`), que es lo que
lee `useForm().errors` con `errorBag`.

## API de página de bajo nivel

La forma normal es `page(...)` + builders + `x.respondPage(p)`. Las piezas
exportadas para tests/tooling son:

- `pageJson(ia, x, p, info)`: el page object como string.
- `shellHtml(ia, x, p, body)`: el documento HTML con el page JSON embebido.
- `pageResponse(ia, x, p, status = 200)`: `Response` puro; elige JSON/HTML.
- `respondPage(x, ia, p, status = 200)`: la forma pura con el adapter.
- `respondPage(x, p, status = 200)`: el terminal que lee el binding.
- `addProp`/`addMatch`: inserción de bajo nivel cuando un builder no alcanza.
- `PropMode`/`PropFlag`: la regla de inclusión y las flags de merge.
- `propIndex(p, name)`: índice de una prop de página, `-1` si no está.

No uses estas formas para saltearte el binding o el middleware: el handler
normal no recibe el adapter.

## Props

Todos los builders devuelven la misma `Page` (`ref object`), así que se
encadenan como `Router`:

```nim
let p = page("Users/Index")
  .put("users", users)                  # en la carga completa y en el partial que la pide
  .always("total", users.len)           # también en partial reloads
  .optional("permissions", perms)       # solo si un partial la nombra
  .deferred("stats", statsWriter)       # no se calcula hasta que el cliente la pide
  .merge("feed", feed)                  # el cliente concatena el array
  .merge("people", people, matchOn = "id")  # upsert por id
  .prepend("newest", newest)
  .deepMerge("filters", filters)
  .once("countries", countries)         # una vez por sesión del cliente
  .flash("success", "Saved")
  .error("email", "is required")
  .errorIn("login", "password", "too short")
  .withTitle("Users")
  .withUrl("/users")
x.respondPage(p)
```

Formas con writer, para lo que no querés calcular hasta el final:

```nim
proc stats(b: JsonBuilder) =
  b.put(%*{"users": 4, "uptime": "3h"})

p.deferred("stats", stats)
p.putWriter("users", proc (b: JsonBuilder) = b.put(users))
p.mergeWriter("feed", proc (b: JsonBuilder) = b.put(feed), "id")
```

Las formas con valor (`put`, `always`, `optional`, `merge`, `prepend`,
`deepMerge`, `once`, `flash`) son **templates**, no macros. Nimony 0.6.5 no
puede resolver el encoder genérico de `T` dentro de un closure; el template
expande en el call site, donde el tipo es concreto, y guarda un writer
perezoso. La API se ve como un proc y no hay árbol por prop.

### Qué se incluye

| Modo | Carga completa | Partial reload |
|---|---|---|
| `put` | sí | solo si `X-Inertia-Partial-Data` la nombra |
| `always` | sí | sí (salvo `X-Inertia-Partial-Except`) |
| `optional` | no | solo si la nombra |
| `deferred` | no (se anuncia) | solo si la nombra |

`X-Inertia-Partial-Component` tiene que coincidir con el componente de la
página; si no, la request se trata como carga completa. Un partial reload
solo se reconoce cuando hay `only`, `except` o `reset`.

Las props compartidas se evalúan primero y una prop de página con el mismo
nombre la reemplaza.

## Redirects

```nim
proc subscribe(x: Exchange) {.passive.} =
  ...
  x.respond(redirect("/?welcome=Ada"))      # 303, lo que Inertia espera
```

Para un destino externo, desde una visita Inertia:

```nim
x.respond(inertiaLocation("https://example.com/login"))
```

`redirect` y `inertiaLocation` son valores: el handler sigue teniendo un solo
terminal.

## Errores y páginas de error

Bajo `inertiaMiddleware`, un `Fault` se convierte en la página `Error` con el
status real. El cliente recibe `X-Inertia: true` y la pinta como cualquier
otra página; no aparece el modal de diagnóstico.

```nim
proc usersShow(x: Exchange) {.passive.} =
  if not found:
    x.fail(notFound("user " & $id))   # 404 -> page("Error") con status y detail
  else:
    x.respondPage(page("Users/Show").put("user", user))
```

Un 500 explícito conserva el status y el mensaje seguro, pero no el detalle:

```nim
x.fail(internal("demo: an intentional fault"))
# 500, component Error, message Internal Server Error, sin prop detail
```

La misma regla vale fuera de Inertia: `problemJson()` y `faultText()` omiten
el `detail` de un `Internal`. `detailOf(internal(...))` es para el log, nunca
para el body.

La página se puede forzar con un status propio:

```nim
x.respondPage(page("Error").put("status", 404), status = 404)
```

`respondPage(..., status = 200)` y `pageResponse(ia, x, p, status)` preservan
el status en las dos representaciones (JSON para una visita, HTML con el shell
para una navegación). El componente se configura con `errorComponent` (default
`"Error"`, vacío apaga el puente) o `withErrorPage(ia, "Error")`.

El fallback 404 del router también pasa por el puente: una URL con typo es una
página `Error`, no `problem+json`. Para que un subárbol API montado adentro
del router Inertia conserve su formato, montale su propio renderer con
`.render(problemJson())`: el puente no pisa un renderer explícito
(`rendererSet`).

El 409 de versión sigue siendo 409 + `X-Inertia-Location`, sin página. El 413
de body demasiado grande se responde antes del dispatch y sigue siendo
`problem+json`. Los detalles, las limitaciones de Nimony con los 500 y el plan
de request IDs/logging están en
[inertia-error-handling.md](inertia-error-handling.md).

## El shell y el SSR

`RootTemplate` es un `ref object` con un `render: proc (ctx: RootContext): string`.
El contexto trae `id`, `entry`, `title`, `url` y `pageJson` (ya escapado para
`<script>`). El shell por defecto es `defaultRoot()`; se reemplaza con
`withRoot`:

```nim
let ia = inertia(version = "1", title = "Paper")
  .withRoot(rootTemplate(proc (ctx: RootContext): string {.closure.} =
    "<!doctype html><html><head><title>" & escapeHtml(ctx.title) &
    "</title></head><body><script data-page=\"" & ctx.id &
    "\" type=\"application/json\">" & ctx.pageJson & "</script>" &
    "<div id=\"" & ctx.id & "\"></div><script type=\"module\" src=\"" &
    ctx.entry & "\"></script></body></html>"))
```

Un template engine de SSR estático entra acá: recibe el mismo contexto y
devuelve el documento. El adapter no sabe quién lo generó. Ese `ia` se pasa a
`inertiaMiddleware(ia)`, igual que cualquier otro. `examples/inertia/styled` es
el ejemplo mínimo de este seam.

## JSON: por qué `%*` y no `JsonWriter`

`jot` ofrece dos caminos: `JsonWriter` (texto directo, sin DOM) y `%*`
(construye un `JsonTree`, que después se serializa con `$`).

El page object usa `%*`:

- la forma del documento es fija y declarativa: se lee como el JSON que sale;
- los props se construyen una sola vez con `JsonBuilder` (solo los incluidos;
  un deferred no ejecuta su writer);
- el resultado se serializa una sola vez, al final.

El costo frente a `JsonWriter` es un recorrido O(payload) y una copia de cada
subárbol de props al árbol del documento. En una página Inertia típica son
unos pocos KB, muy por debajo de la DB o del render. Si alguna vez se mide
que pesa, el ensamblado interno se cambia a `JsonWriter` sin tocar la API
pública: los writers de las props ya escriben contra `JsonBuilder`.

La decisión está documentada también del lado del cliente, en el roadmap de
`drift` (`../drift/docs/roadmap.md`).

## El cliente: qué maneja drift

El protocolo lo implementa `@inertiajs/core`, que `drift` usa. El servidor
manda toda la metadata v3. Lo que el MVP de `drift` expone hoy:

| Metadata | Servidor | drift hoy |
|---|---|---|
| Página inicial, visitas, versión | sí | sí |
| Partial reloads, merge, prepend, deep merge | sí | sí (core) |
| Deferred | sí | sí: el core pide el prop y aparece en `props` |
| Once | sí | sí (core) |
| Errores y flash | sí | `useForm().errors`, `page.flash` |
| Live props, scroll props, `<Deferred>`, `<WhenVisible>`, polling | no | no |

Live props quedan afuera a propósito: necesitan un transporte websocket que
el stack no tiene.

## Tests

```sh
export NIMONY=$HOME/Development/projects/nimony-src/bin/nimony
./run-tests.sh                   # incluye test_inertia_*.nim
./tests/inertia_integration.sh   # compila examples/inertia/app y lo maneja con curl
```

El integration prueba: primera pintura HTML, visita JSON, 409 de versión,
partial reload, deferred, path params, errores de validación, 303, páginas de
error (404 de ruta y de handler, 403, 500 sin detalle, HTML y JSON) y el 413
de body limit, que sigue siendo `problem+json` aunque la visita sea Inertia.

## Limitaciones conocidas

- Live props, scroll props y polling no están implementados.
- `X-Inertia-Reset` se decodifica pero todavía no se aplica (reset de
  infinite scroll).
- No hay sesiones: el ejemplo pasa el flash por la query del redirect.
- El servidor no sirve archivos estáticos; en desarrollo Vite sirve el entry
  y las páginas.
- `respondPage(p)` necesita que `inertiaMiddleware` esté montado en el
  subárbol; sin el binding responde 500.
- Un 413 (body demasiado grande) se responde antes del dispatch, así que sigue
  siendo `problem+json` aunque la visita sea Inertia.
- `requestIdMiddleware` ya provee un id por request (header y scope). Lo que
  todavía falta es logging estructurado del 500 para correlacionar ese id con
  el error.
- Nimony 0.6.5 no puede producir un stack trace en el backend C, y
  `std/stacktraces` solo camina amd64 en el backend nativo (esta máquina es
  arm64). Tampoco se pueden atrapar los panics (bounds check, assert): son
  fatales. Un 500 de la página cubre faults explícitos y `ErrorCode`
  atrapados, no cualquier defecto. El trace, si algún día existe, va al log,
  nunca a la página. Ver
  [inertia-error-handling.md](inertia-error-handling.md#diagnostics-request-ids-implemented-logs-and-traces-not-implemented).
- Nimony 0.6.5: argumentos con nombre con `=`, `App` a nivel de módulo cuando
  el middleware captura, y las props con valor son templates por la
  resolución genérica.
