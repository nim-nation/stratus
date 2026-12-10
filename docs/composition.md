# Composición

Esta es la guía de estilo del stack. El objetivo es que un handler se lea como
una frase: datos que fluyen, un solo terminal HTTP.

## Paquetes

Dependencias (`A -> B` significa que A depende de B):

```text
stratus -> vessel + jot + glyph
glyph   -> std
anchor  -> stratus + vessel
helm    -> anchor + stratus + vessel
helm/inertia -> helm + stratus + jot
breeze  -> vessel + stratus + siphon + tide + anchor + helm
siphon  -> std
tide    -> std/result
lattice -> std + nifcore
tome    -> lattice
yurt    -> lattice
pulse/ws, pulse/queue -> std
pulse/stratus -> pulse + stratus
pulse/inertia -> pulse + stratus + jot
```

`lattice` es el modelo de datos NIF y el códec compartido; `tome` (TOML) y
`yurt` (YAML) son front-ends que solo agregan parser/writer/plugin.

`stratus` define `Exchange`, `Response`, `Headers` y `Middleware`;
`anchor` y `helm` los usan. La app los compone con `.around(...)`.
`stratus` no importa `anchor` ni `helm`; `breeze` es el único que conoce
`siphon` y el store de sesiones a la vez.

## Principio

- **Datos value-first**: `q.findOne(User, db)`, `r.toFault()`.
- **HTTP Exchange-first**: `x.resolve(k)`, `x.respondJson(result)`.
- **Un solo terminal**: el handler termina en `respond` o `respondJson`.
- **El `Result` vive hasta el borde**: no hay `must`/`unwrap` en el medio.
- **Cálculo y efecto separados**: la query produce un `let`; el `respond` es
  la línea siguiente.

El sujeto cambia una sola vez, y a propósito: el pipeline de datos termina y el
`Exchange` responde. Eso no es mezclar estilos; es separar el cálculo del efecto.

## ADL y límites de paquete

Nimony considera las rutinas exportadas del módulo que declara el tipo de un
argumento, aunque ese módulo no esté importado (`doc/language.md`, "Routines
attached to argument types"). Es ADL por diseño, no una fuga del compilador:
solo entran procs con `*` y con un parámetro del tipo; lo privado y lo que no
menciona el tipo queda fuera. Nim 2.x no hace esto, así que no es la
referencia para decidir si un caso es un bug.

Consecuencias para el stack:

- La API pública de un tipo viaja con el tipo. Si un proc no debe ser
  alcanzable, no se exporta; no hay `import` que lo esconda.
- Un helper de política de app (cargar `.env`, imprimir y salir) va en un
  módulo opt-in como `loam/boot`, nunca en el core del paquete.
- En ejemplos y apps, igual conviene el `import` explícito: deja escrita la
  dependencia aunque ADL la resuelva sin él.
- `stratus/src` no conoce `loam`. Los ejemplos son env-only (`std/envvars`):
  no cargan `.env` ni usan `-p:../loam/src`. Las dependencias se obtienen con
  `pnak fetch` en `deps/` y `nimony.paths` es un bloque gestionado por pnak
  (`src` + `deps/*/src`); no se edita a mano ni se agregan rutas `../`.

## Golden path

```nim
proc getUser(x: Exchange) {.passive.} =
  let id = Query[int](name: "id").get(x)
  let db = x.resolve(kDb)
  let u = db.query(users).where(users.id == id).findOne(User, db)
  x.respondJson(u)
```

Lease: “traé el User con query(users), where(id), findOne(User, db); después
respondé JSON”.

## Nimony 0.6.5

Nimony no soporta UFCS genérico con corchetes:

```nim
q.findOne[User](db)   # error: undeclared field: 'findOne'
```

La forma portable usa un `typedesc`:

```nim
q.findOne(User, db)
q.findAll(User, db)
```

En una **llamada**, los argumentos con nombre llevan `=`:

```nim
inertia(version = "1")   # sí
inertia(version: "1")    # no: se parsea como construcción de objeto
```

## Middleware

- Una **fábrica** de middleware es pura: `func nombre(...): Middleware`.
  No lleva `.passive`; corre en `seal()`, no por request.
- El `Handler` que devuelve sí es `{.passive, closure.}` y puede llamar
  `next` o no hacerlo (short-circuit).
- El handler conserva **un solo terminal**: `respond`/`respondJson`.
  El post-proceso muta `x.pending` o un `var Response`; nunca responde de
  nuevo.
- Por ruta: `routes().get("/x").around(mw).handle(h)`.
- Por subárbol: `group("/api").around(mw).onResponse(f)`. Es la forma
  recomendada; `mount("/api", routes()...)` sin grupo es de bajo nivel.
- Request ids: `around(requestIdMiddleware())` (módulo
  `stratus/http/requestid`). El handler lee `requestId(x)`; el header y el
  binding son parte de la misma política.

```nim
func withServerTag(): Middleware =
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      next(x)
      x.pending.setHeader("x-stratus", "demo")
```

## Grupos

Un grupo es un `Router` con prefijo. **Es la forma recomendada para
organizar una app**: un módulo no repite `/api` en cada ruta y comparte
middleware y renderer con todo el subárbol. El ejemplo compilable es
`examples/hello/main.nim`.

```nim
let api = group("/api")
  .render(problemJson())
  .around(requireApiKey())
  .get("/users", listUsers)

let app = stratus(g)
  .around(withServerTag())
  .mount(api)
```

- `group(p)` construye; `mount` adjunta. El prefijo se compone en
  `seal()`; `dispatch` sigue viendo una tabla plana.
- Middleware y renderer se heredan por subárbol. Un `.render(f)` del hijo
  pisa el del padre.
- `mount("/otro", g)` compone: `/otro` + `g.prefix`.
- Los prefijos son estáticos. Un `:param` va en la ruta, no en el grupo.
- Un grupo por prefijo. Para partir rutas del mismo prefijo, anidá subgrupos
  dentro de un grupo común.
- Preferí `group("/api")` a `mount("/api", routes()...)`: el grupo tiene
  nombre, se reutiliza y se anida. No uses `mount("/", ...)` para dar
  middleware a una ruta; usá `RouteDef` o un grupo.

## Assets y SPA

Los archivos estáticos son un valor, no un handler raíz: se leen una vez al
boot y se montan como grupo.

```nim
let site = assetsIn("dist/assets")       # build de Vite (verbatim)
let app = stratus(g).mount(staticRouter(site))
```

- `assetsOf(dir, names)` para una lista explícita (falta un archivo = `Err`
  al arrancar); `assetsIn(dir)` para un directorio construido (ausente =
  vacío, el modo dev). El naming decide el cache: `nmHashed` → immutable,
  `nmVerbatim` → `no-cache` + ETag.
- No declares una ruta comodín para assets: `staticRouter` registra una GET
  por archivo y su 404 es `problem+json`, así un chunk faltante no se
  renderiza como página.
- Una SPA agrega la política de navegación, no un segundo router:

```nim
let dist = case assetsIn("dist", prefix = "/")
  of Ok(a): a
  of Err(e):
    echo "assets: ", $e
    quit(1)

let app = stratus(g)
  .around(spaFallback(dist))             # 404 + Accept html -> index
  .mount(staticRouter(dist))
```

  `spaFallback` reescribe sólo un 404 **no matcheado**; un 404 de una ruta,
  un JSON o un archivo bajo `skip` ("/assets/") conservan su status. El
  ejemplo compilado es `examples/static-spa/`.
- En Inertia no se declara nada: `inertia(ui = "ui-dist/assets")` sirve el
  build y linkea su CSS desde el shell por defecto (ver
  [inertia.md](inertia.md)).

## Terminales

- `x.respondJson(Result[T, DbError])`: Breeze aplica la política
  `DbError -> DbFailure -> Fault`.
- `x.respondJson(result.toFault())`: la traducción del error es visible.
- `x.respond(Result[T, Fault])`: respuesta no JSON.
- `x.respond(value)`: respuesta directa sin `Result`.
- `x.respond(view)`: una página como `View`; es el terminal único de vistas,
  venga de folio (`Doc`) o de Inertia. `document` es la representación HTML,
  `representation` la de máquina; el productor elige.
- `x.respond(p)`: Inertia. La página lee el adapter que `inertiaMiddleware`
  bindeó en el scope de la request. `respondPage(p)` es el alias y
  `respondPage(x, ia, p)` la forma pura para tests. Un fault bajo el
  middleware se renderiza como la página `Error` con el status real.
- `x.fail(f)`: el `FaultRenderer` montado recibe la request
  (`render(x, f)`); `problemJson` la ignora. Un `.render(...)` explícito de
  un subárbol no se pisa desde un middleware de fallback. Los renderers por
  defecto ocultan el `detail` de un 500.
- `x.get(Body())`: el body ya fue leído con `Config.bodyLimit`; `Body.limit`
  todavía no se aplica. Si necesitás un límite por ruta, esperá el extractor
  que devuelve `Result`.

## Dónde vive cada cosa

| Necesidad | Paquete |
|---|---|
| Tipo `Result` | `std/result` |
| `map`/`flatMap`/`mapErr`/`orElse` | `tide` |
| `respond`/`respondJson`/`get`/`fail` | `stratus` |
| `Fault`/`problemJson`/`FaultRenderer` | `stratus/http` |
| `findOne`/`findAll` | `siphon` |
| `%*`/`JsonBuilder`/`JsonWriter` | `jot` |
| `LocalKey`/`bindLocal`/`local` (contexto por request) | `vessel` |
| `View`/`document`/`representation`/`viewFaults` | `stratus/http/view` |
| `assetsOf`/`assetsIn`/`url` (valor, solo std) | `stratus/assets` |
| `staticRouter`/`assetHandler`/`tryAssets` (serving) | `stratus/http/assets` |
| `page`/`respond(page)`/`respondPage`/`inertia` | `stratus/http/inertia` |
| `requestIdMiddleware`/`requestId(x)` | `stratus/http/requestid` (usa `glyph`) |
| `cookies(x)`/`setCookie`/CSRF | `anchor` |
| `withSessions`/`sessionOf` | `helm` |
| Flash/errores/flags de sesión para Inertia | `helm/inertia` |
| Metadata `liveProps` | `stratus/http/inertia` |
| Socket y envelopes live | `pulse/stratus` + `pulse/inertia` |
| Transporte live del cliente | `drift` (`pulseLive`) |
| Store SQLite de sesiones | `breeze/session_store` |
| `DbError`/`DbFailure -> Fault` | `breeze` |
| `dep` | `breeze` |
| `must`/`unwrap` | no va |

## Anti-patrones

```nim
# No: el efecto de control corta la frase.
let u = x.must(db.query(users).findOne(User, db))
x.respondJson(u)

# No: mezcla el sujeto de datos con el sujeto HTTP en el medio.
let u = db.query(users).findOne(User, db).must(x)

# No: UFCS genérico con corchetes.
db.query(users).findOne[User](db)

# No: meter la query dentro del respond.
x.respondJson(db.query(users).findOne(User, db))
```

```nim
# Sí: cálculo y efecto en dos líneas, un solo terminal.
let u = db.query(users).where(users.id == id).findOne(User, db)
x.respondJson(u)
```

## Regla para nuevas helpers

Breeze solo contiene glue que necesita al menos dos de `vessel`,
`stratus`, `siphon`, `anchor` o `helm`. Si es composición genérica de
`Result`, va en tide. Si es HTTP puro, va en stratus. Si es SQL, va en
siphon.

## Sesiones, live props e Inertia

`anchor` no necesita un adapter de Inertia: solo expone cookies y CSRF.
`helm/inertia` traduce `takeFlash`, los errores de sesión y los flags de
historial a los providers del adapter; el page object sigue sin conocer
sesiones. El prop `auth` corresponde al paquete de auth, no a `helm`.

`pulse/inertia` es la mitad wire de live props: subscribe/unsubscribe,
envelopes `__inertia`, `toOthers` y canales public/private. `stratus` solo
emite `liveProps`; `pulse/stratus` monta el socket y `drift` expone
`pulseLive` como transporte de `@inertiajs/core`. Ni `stratus` importa pulse
ni pulse importa la capa Inertia del kernel.
