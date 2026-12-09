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
  x.respond(page("Home").put("message", "Hello"))

# El adapter vive en el closure del middleware; el handler no lo recibe.
let app = stratus(newGraph())
  .around(inertiaMiddleware(inertia(version = "1", title = "Nimony × drift",
                                   shared = sharedProps)))
  .mount(routes().get("/", home))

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
x.respond(page("Home").put("message", "Hello"))
```

`x.respondPage(p)` queda como alias del mismo terminal; el verbo
canónico es `respond`, igual que folio con un `Doc`.

## La config no viaja por el handler

`inertiaMiddleware(ia)` bindea el adapter en el scope de la request y después
hace el handshake. `respond(p)` lo lee de ahí:

```nim
# composición (una vez)
let app = stratus(newGraph())
  .around(inertiaMiddleware(inertia(version = "1", title = "…")))
  .mount(routes().get("/", home))

# handler
proc home(x: Exchange) {.passive.} =
  x.respond(page("Home").put("message", "…"))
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
x.respond(page("Home"))
```

Si un handler llama `respond(p)` (o el alias `respondPage(p)`) sin el
middleware, la respuesta es un
500 genérico: es un error de wiring, no una página vacía. El texto
"adapter not bound" queda como detalle interno para el log (cuando exista
logging estructurado), no en el body. Montá `inertiaMiddleware` primero (el
más externo), así los `before` que responden páginas también ven el binding.

Ojo con el orden y los assets: el middleware responde `/assets/*` antes de
llamar a `next`, así que un middleware montado **dentro** (una sesión, un
auth) no ve esos archivos. Si el build tiene que estar detrás de auth,
montá ese middleware antes de `inertiaMiddleware`; si no, los assets son
públicos por diseño.

## Configuración del adapter

```nim
let ia = inertia(
  version = "1",                 # X-Inertia-Version; "" apaga el 409
  title = "Nimony × drift",      # <title> fallback
  id = "app",                    # id del mount y del <script>
  entry = "/src/views/app.tsx",  # módulo que sirve Vite (dev) o el build
  ui = "ui-dist/assets",         # build que el adapter sirve; ausente = dev
  styles = @[],                  # hojas extra; el CSS del build es automático
  shared = sharedProps,          # props de todas las páginas
  errorComponent = "Error")      # componente de la página de error
```

- `version = ""`: no hay handshake de versión; útil para tests, no para
  assets con cache.
- `errorComponent = ""`: apaga el puente de errores y deja el renderer del
  subárbol (normalmente `problemJson`). Si la entry no resuelve `Error`, es
  una alternativa; si la resuelve, no lo apagues.
- `entry` lo escribe el shell. En dev apunta a lo que sirve Vite; en un
  bundle es una de las URLs de `ui`.
- `ui`: el build de Vite que el adapter sirve **él mismo** bajo
  `/assets/*` (Content-Type, cache y ETag del módulo de assets). Se lee una
  vez al boot; ausente es un mount vacío, que es el modo dev. Un path
  desconocido bajo `/assets/` es `problem+json`, nunca la página `Error`
  (con `ui` vacío no hay reserva: en dev Vite es dueño de ese prefijo).
  Un directorio que existe pero no se puede leer también se trata como
  vacío (el constructor no devuelve `Result`); `package.sh` verifica el
  build y `assetsIn` expone el error si lo necesitás en el boot.
  El CSS que sirve se linkea solo desde el shell por defecto (un `withRoot`
  propio tiene que iterar `ctx.styles`): Vite lo extrae y el shell es el
  único HTML. El orden es el del directorio (alfabético); con code-splitting
  y varias hojas, el orden real está en el manifiesto de Vite (diferido,
  ver [enhancements/vite-assets.md](enhancements/vite-assets.md)). `styles`
  agrega hojas externas. Para nombres
  hasheados y resolución automática de entry/CSS desde el build, ver
  [enhancements/vite-assets.md](enhancements/vite-assets.md) (diferido).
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
- En un partial reload las shared son props normales: viaja solo la que el
  cliente pide. El cliente ya tiene las demás en memoria. `sharedAlways` (o
  `sharedAlwaysValue`) es la excepción que sobrevive `only` y `except`.
- El page object siempre lleva `sharedProps` con los nombres declarados, para
  que el cliente sepa qué props son shared en una visita optimista.
- No pongas datos de una sola página en shared: viajan en todas.

## API de request

```nim
if isInertia(x):
  let info = requestInfo(x)
  # info.isInertia, info.prefetch, info.version, info.component
  # info.only, info.exceptData, info.reset, info.exceptOnce
  # info.errorBag, info.scrollIntent
```

- `isInertia(x)` mira la presencia de `X-Inertia` (el valor no importa),
  igual que los adaptadores oficiales.
- `isPrefetch(x)` detecta `Purpose: prefetch`.
- `matchesOnly`/`matchesExcept` aplican la regla bidireccional de paths
  anidados que usa `page.nim`.
- `requestInfo(x)` decodifica todos los headers una vez; es lo que usa
  `page.nim`. No inventes otra política de partial reload.
- `currentUrl(x, override)` devuelve path + query, o el override de
  `withUrl()`.
- `addVary(r)` agrega `X-Inertia` sin duplicar tokens existentes.
- `inertiaLocation(url, status = 409)` produce el 409 +
  `X-Inertia-Location` para un full visit/external redirect.
- `splitList(s)` es el parser de listas separadas por coma; está exportado
  para tests y adapters.

`X-Inertia-Reset` se aplica: suprime la metadata de merge/prepend/deep y
marca `reset: true` en `scrollProps`. `X-Inertia-Infinite-Scroll-Merge-Intent:
prepend` mueve un merge a `prependProps` en el partial.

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
  "onceProps": { "countries": { "prop": "countries" } },
  "sharedProps": ["auth", "app"],
  "scrollProps": { "users": { "pageName": "page", "currentPage": 2, "previousPage": 1, "nextPage": 3 } },
  "liveProps": { "messages": { "listeners": [{ "channel": { "type": "public", "name": "chat" }, "events": ["message.created"] }] } },
  "clearHistory": false,
  "encryptHistory": false,
  "preserveFragment": false,
  "preserveBigIntegers": false
}
```

`props` incluye `errors` siempre: plano para la bolsa por defecto y anidado
para las bolsas con nombre (`props.errors.login.password`), que es lo que
lee `useForm().errors` con `errorBag`. Si el cliente manda
`X-Inertia-Error-Bag`, la bolsa por defecto se anida bajo ese nombre.

## API de página de bajo nivel

La forma normal es `page(...)` + builders + `x.respond(p)`. Las piezas
exportadas para tests/tooling son:

- `pageJson(ia, x, p, info)`: el page object como string.
- `shellHtml(ia, x, p, body)`: el documento HTML con el page JSON embebido.
- `pageView(ia, x, p, status = 200)`: la página como `View`, eligiendo la
  representación (shell o page object) según la request.
- `pageResponse(ia, x, p, status = 200)`: `Response` puro;
  `pageView(...).intoResponse()`.
- `respond(x, p, status = 200)`: el terminal que lee el binding.
- `respondPage(x, ia, p, status = 200)`: la forma pura con el adapter.
- `respondPage(x, p, status = 200)`: alias del terminal.
- `addProp`/`addMatch`: inserción de bajo nivel cuando un builder no alcanza.
- `PropMode`/`PropFlag`: la regla de inclusión y las flags de merge.
- `propIndex`/`liveIndex`/`scrollIndex`: índice de una prop, `-1` si no está.
- `livePublic`/`livePrivate`/`liveListener`: metadata de live props.
- `scrollMeta`/`scrollMetaS`/`pageValue`: metadata de paginación numérica o
  cursor; `JsonNode` es un cursor, no un `ref` nulleable.
- `liveWriter`/`scrollWriter` y `deferredMerge`/`deferredPrepend`/
  `deferredDeepMerge`/`deferredOnce`: las variantes con writer.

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
  .once("roles", roles, key = "roles", fresh = true)
  .deferredMerge("activity", activityWriter, matchOn = "id")
  .live("messages", messages,
    listeners = @[liveListener(livePublic("chat"), @["message.created"])])
  .scroll("users", usersPage, scrollMeta("page", 2, 1, 3), matchOn = "id")
  .withEncryptHistory()
  .flash("success", "Saved")
  .error("email", "is required")
  .errorIn("login", "password", "too short")
  .withTitle("Users")
  .withUrl("/users")
x.respond(p)
```

Formas con writer, para lo que no querés calcular hasta el final:

```nim
proc stats(b: JsonBuilder) =
  b.put(%*{"users": 4, "uptime": "3h"})

p.deferred("stats", stats)
p.putWriter("users", proc (b: JsonBuilder) = b.put(users))
p.mergeWriter("feed", proc (b: JsonBuilder) = b.put(feed), "id")
```

Los paths con punto se filtran como props separadas: un partial `only:
["user.name"]` manda `user.name` y no `user.role`. Si declarás un objeto
entero con `put("user", %*{...})`, el valor viaja entero; para filtrado
interno declaralo con paths separados (`put("user.name", ...)`).

Las formas con valor (`put`, `always`, `optional`, `merge`, `prepend`,
`deepMerge`, `once`, `flash`) son **templates**, no macros. Nimony 0.6.5 no
puede resolver el encoder genérico de `T` dentro de un closure; el template
expande en el call site, donde el tipo es concreto, y guarda un writer
perezoso. La API se ve como un proc y no hay árbol por prop.

### Qué se incluye

| Modo | Carga completa | Partial reload |
|---|---|---|
| `put` | sí | solo si `X-Inertia-Partial-Data` la nombra |
| `always` | sí | sí, incluso con `X-Inertia-Partial-Except` |
| `optional` | no | solo si la nombra |
| `deferred` | no (se anuncia) | solo si la nombra |

`X-Inertia-Partial-Component` tiene que coincidir con el componente de la
página; si no, la request se trata como carga completa. Un partial reload
solo se reconoce cuando hay `only`, `except` o `reset`.

Las props compartidas se evalúan primero y una prop de página con el mismo
nombre la reemplaza. En un partial reload se filtran como cualquier `put`,
salvo `sharedAlways`.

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

El middleware normaliza además las respuestas que no usan esos helpers:

- un `301`/`302` después de `PUT`, `PATCH`, `DELETE` o `QUERY` pasa a `303`;
- un `Location` externo (no empieza con `/`) en una visita Inertia pasa a
  `409 + X-Inertia-Location`, que es la forma de pedir un full visit;
- un `Location` con `#` pasa a `409 + X-Inertia-Redirect` para que el browser
  conserve el fragmento; en un prefetch no se convierte;
- un `200` con body vacío redirige con `303` al path del `Referer` (o `/`);
- el `409` de versión vieja incluye `X-Inertia-Version`.

## Errores y páginas de error

Bajo `inertiaMiddleware`, un `Fault` se convierte en la página `Error` con el
status real. El cliente recibe `X-Inertia: true` y la pinta como cualquier
otra página; no aparece el modal de diagnóstico.

```nim
proc usersShow(x: Exchange) {.passive.} =
  if not found:
    x.fail(notFound("user " & $id))   # 404 -> page("Error") con status y detail
  else:
    x.respond(page("Users/Show").put("user", user))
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
x.respond(page("Error").put("status", 404), status = 404)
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
El contexto trae `id`, `entry`, `title`, `url`, `pageJson` (ya escapado para
`<script>`) y `styles` (las hojas que el shell linkea). El shell por defecto es `defaultRoot()`; se reemplaza con
`withRoot`. Un shell propio **tiene** que renderizar `ctx.styles` o el CSS
que Vite extrajo no llega al browser:

```nim
let ia = inertia(version = "1", title = "Paper")
  .withRoot(rootTemplate(proc (ctx: RootContext): string {.closure.} =
    result = "<!doctype html><html><head><title>" & escapeHtml(ctx.title) &
      "</title>"
    for href in ctx.styles:
      result.add "<link rel=\"stylesheet\" href=\"" & escapeHtml(href) & "\">"
    result.add "</head><body><script data-page=\"" & ctx.id &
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
| Live props | sí | `pulseLive` + `liveProps` |
| Scroll props | sí | `<InfiniteScroll>` |
| Deferred / WhenVisible | sí | `<Deferred>` / `<WhenVisible>` |
| Polling / prefetch | sí | `usePoll` / `usePrefetch` |
| Head management | n/a | `<Head>` (Solid `useHead`) |

### Recorrido de `/labs` y `/labs/props`

Los ejemplos `app` y `styled` montan las dos páginas; son la documentación
ejecutable de los ayudantes de cliente y del ciclo de vida de los props.

`/labs` — ayudantes de cliente:

| Tarjeta | Qué prueba | Qué mirar |
|---|---|---|
| `useProp` + `usePoll` | Un prop con `loaded`/`loading` y un poll de 5 s con `only: ['message', 'servedTick']` | `servedTick` sube en cada tick: es el contador del servidor |
| `useRemember` | Estado en la entrada de historial, con key | El contador sobrevive Back/Forward, no una visita nueva |
| `useHttp` | POST que no navega (`/labs/api` devuelve el eco) | El JSON de respuesta y que la URL no cambia |
| `Form` | `FormData` nativo + visita Inertia | El 303 vuelve con `?sent=<note>` y la página lo muestra |
| Log de eventos | `router.on('start'\|'finish'\|'prefetched')` | Un request por acción; `only=...` cuando es partial |

`/labs/props` — props del servidor:

| Tarjeta | Qué prueba |
|---|---|
| `optional` + `<WhenVisible>` | `lazy` no viaja en la primera respuesta; se pide al entrar en viewport |
| `deferred` + `<Deferred>` | `stats` se calcula después del primer paint; el slot trae `reloading` |
| "Deferred se vuelve a diferir" | El request extra que core agrega en cada visita |
| `usePrefetch('/feed')` | El cache del **target**, no el de la página actual |

### Deferred se vuelve a diferir

`@inertiajs/core` pide **todos** los `deferredProps` de la respuesta en
**cada visita**: `router.reload`, `usePoll`, `WhenVisible` y un `<Link>` a la
misma página incluidos. No es un bug de `stratus` ni de `drift`; los e2e de
core lo afirman (`tests/deferred-props.spec.ts`: "we are not caching deferred
props after reload", "props will re-defer if a link is clicked to go to the
same page again"). Es también lo que alimenta el `reloading` de
`<Deferred>`.

Consecuencia de diseño: **no pongas un prop diferido en una página que
pollea** (o que pagina con `router.reload`), porque cada tick cuesta un
request más y el servidor recalcula el prop. Por eso `stats` vive en
`/labs/props` (sin poll) y `demoHome` no declara props diferidos: `Load more`
del Home hace un solo partial reload.

Cómo se hace bien:

- Revalidar a mano: `router.reload({ only: ['stats'] })`.
- Si el poll **sí** quiere el diferido fresco, pedilo en el mismo partial:
  `usePoll(5000, { only: ['message', 'stats'] })`. El servidor lo resuelve en
  esa respuesta, deja de listarlo en `deferredProps` y no hay segundo
  request. El test de integración lo cubre (`only=message,stats`).
- Si no querés recalcularlo cada tick, movelo a una página sin poll (lo que
  hace el ejemplo).

## Live props con pulse

El servidor no conoce pulse: `stratus/http/inertia` solo arma la metadata
`liveProps`. El socket y el publisher viven en `pulse`.

```nim
import pulse, pulse/stratus, pulse/inertia

let hub = newHub()
let live = newLiveHub(hub)

proc chatPage(x: Exchange) {.passive.} =
  x.respond(page("Chat")
    .live("messages", messages,
      listeners = @[liveListener(livePublic("chat"),
                                 @["message.created"])]))

proc sendMessage(x: Exchange) {.passive.} =
  # ... guardar el mensaje ...
  discard live.publishTo(x, public("chat"), "message.created",
                         %*{"messages": next})
  x.respond(redirect("/"))

let app = stratus(newGraph())
  .around(inertiaMiddleware(ia))
  .mount("/", routes()
    .get("/", chatPage)
    .post("/messages", sendMessage)
    .ws("/live", hub, proc (s: Session) {.passive.} = liveLoop(s)))
```

- `InertiaChannel`/`livePublic`/`liveListener` son los tipos del page object.
  `LiveChannel`/`public` son los de `pulse/inertia`; se llaman distinto para
  que un import de ambos no colisione.
- `live.publishTo` lee `X-Socket-Id` y lo pasa como `exceptSocketId`, así la
  pestaña que originó el cambio no lo aplica dos veces.
- El envelope lleva `event`, `props`, `channel` y opcionalmente `socketId`.
  Core lo entrega al transporte de `drift` (`pulseLive`).
- `docs/inertia-live.md` de pulse tiene el contrato y el estado del transporte.

## Sesiones, flash y errores con helm

`helm/inertia` llena los providers del adapter; el kernel no importa helm.

```nim
let ia = withInertiaSessions(inertia(version = "1"))
let app = stratus(newGraph())
  .around(withSessions(store, cfg))      # primero: el provider necesita la sesión
  .around(inertiaMiddleware(ia))
  .mount("/", routes()...)
```

```nim
proc subscribe(x: Exchange) {.passive.} =
  let s = sessionOf(x)
  let errors = @[ErrorEntry(bag: "", field: "email", message: "required")]
  if errors.len > 0:
    s.putErrors(errors)                  # se consume en la próxima página
    x.respond(redirect("/subscribe"))
  else:
    s.flash("success", "Welcome!")
    x.respond(redirect("/subscribe"))
```

- `putErrors`/`flashErrors` escriben `props.errors`; `flash` escribe
  `page.flash`.
- `markClearHistory`, `markEncryptHistory` y `markPreserveFragment` setean los
  flags de la próxima página.
- Flash, errores y flags se consumen una sola vez.
- Límite actual de helm: `Session.flash` guarda strings. Para un flash con
  objetos, usá `page.flash(name, value)` en el handler que renderiza la página
  o extendé el payload de helm.
- Ejemplo completo: repo `nim-nation/examples`, `apps/inertia-session`.

## Scroll props

```nim
x.respond(page("Users")
  .scroll("users", pageOfUsers,
    scrollMeta("page", current = 2, previous = 1, next = 3),
    matchOn = "id"))
```

El page object anuncia `scrollProps` y el merge path `users.data` (el wrapper
por defecto es `data`). `X-Inertia-Reset` marca `reset: true` y suprime el
merge; `X-Inertia-Infinite-Scroll-Merge-Intent: prepend` mueve el merge a
`prependProps`.

## Tests

```sh
export NIMONY=nimony
./run-tests.sh                   # incluye test_inertia_*.nim
./tests/inertia_integration.sh   # compila examples/inertia/app y lo maneja con curl
```

El integration prueba: primera pintura HTML, visita JSON, 409 de versión,
partial reload, deferred, path params, errores de validación, 303, páginas de
error (404 de ruta y de handler, 403, 500 sin detalle, HTML y JSON) y el 413
de body limit, que sigue siendo `problem+json` aunque la visita sea Inertia.
`tests/inertia_extras.sh` en el repo `nim-nation/examples` agrega live props
(metadata + POST) y sesiones (errores, flash, fragment redirect y
preserveFragment).

## Limitaciones conocidas

- Live props public/private están implementados con pulse. Presence,
  encrypted-private y multi-node siguen en el roadmap de pulse.
- `rescuedProps` todavía viaja como `[]`: los writers de props son
  no-raising en Nimony 0.6.5, así que un deferred que falla no se puede
  rescatar sin cambiar el tipo del writer. Documentado, no simulado.
- El flash de helm guarda strings; un flash con JSON arbitrario necesita
  `page.flash` o extender el payload de helm.
- SSR sigue fuera: el shell es un `RootTemplate`, pero renderizar Solid
  requiere un runtime JS. No hay sidecar de Node por decisión del stack.
- El servidor sirve su propio build cuando se le pasa `ui`: una GET por
  archivo bajo `/assets/`, con la política de assets del kernel. El switch
  es la **presencia del directorio**, no el modo: la misma app puede pasar
  siempre `ui` y en dev el set queda vacío, con Vite sirviendo el entry y las
  páginas. Los assets son un snapshot del boot: se reinicia al rebuild.
- `respond(p)`/`respondPage(p)` necesitan que `inertiaMiddleware` esté
  montado en el subárbol; sin el binding responde 500.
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
